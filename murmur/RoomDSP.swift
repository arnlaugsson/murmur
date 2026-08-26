import AVFoundation

// MARK: - Seat

/// Where you're sitting. One recording, three rooms — the difference is entirely
/// real-time DSP, which is why "by the window" is a set of parameters rather than
/// a second audio file.
enum Seat: String, CaseIterable, Identifiable, Sendable {
    case counter = "Counter"
    case cornerTable = "Corner table"
    case window = "By the window"

    var id: String { rawValue }

    static let `default`: Seat = .cornerTable

    /// What you actually hear from this seat. Not currently shown in the menu —
    /// it read as clutter there — but kept because it's the clearest description
    /// of what each seat's DSP actually does, and it's used in the README.
    var detail: String {
        switch self {
        case .counter: return "Espresso hiss, chatter up close"
        case .cornerTable: return "Voices blur together"
        case .window: return "Muffled, with traffic outside"
        }
    }

    /// Rule of thumb behind these numbers: distance in a real room reads as
    /// *darker* and *wetter*, not merely quieter. So each step out from the
    /// counter drops the low-pass corner, raises the reverb mix, and trims gain.
    var room: RoomSettings {
        switch self {
        case .counter:
            return RoomSettings(lowPassHz: 12_000, presenceDB: 1.5, lowShelfDB: -1.0,
                                reverbWetDry: 8, gainDB: 0, bleed: 0)
        case .cornerTable:
            return RoomSettings(lowPassHz: 6_000, presenceDB: 0, lowShelfDB: 0,
                                reverbWetDry: 18, gainDB: -2, bleed: 0)
        case .window:
            return RoomSettings(lowPassHz: 2_000, presenceDB: -2.0, lowShelfDB: 2.0,
                                reverbWetDry: 28, gainDB: -4, bleed: 0.03)
        }
    }
}

struct RoomSettings: Sendable {
    /// Low-pass corner — the main "distance through air and furniture" control.
    let lowPassHz: Float
    /// Parametric trim around 3 kHz, where speech intelligibility lives.
    let presenceDB: Float
    /// Low shelf at 200 Hz — muffled rooms keep their bottom end.
    let lowShelfDB: Float
    /// 0...100 wet/dry mix into the reverb.
    let reverbWetDry: Float
    /// Overall trim.
    let gainDB: Float
    /// Street-noise bleed level, 0 = off. Calibrated against a scene normalised
    /// to -23 LUFS (which `tools/prep-scene.sh` guarantees) to land roughly
    /// 14 dB under the recording — present, but never competing with it.
    /// Verify with `tools/render-seats.swift`; at 0.16 the traffic was *louder*
    /// than the cafe.
    let bleed: Float
}

// MARK: - Graph

/// Owns the room half of the audio graph:
///
///     source ──► eq ──► reverb ──────────► mainMixer
///     bleed  ──────────► bleedMixer ─────► mainMixer
///
/// Because the DSP lives in the node graph rather than in a per-buffer callback,
/// changing seats is just a parameter write: instant, and with no need for the
/// ring-buffer/reflush/mute machinery a buffer-processing design would require.
@MainActor
final class RoomDSP {
    private let eq = AVAudioUnitEQ(numberOfBands: 3)
    private let reverb = AVAudioUnitReverb()
    private let bleedMixer = AVAudioMixerNode()
    private var bleedSource: AVAudioSourceNode?

    /// Attach every node and wire `source` through the room into the main mixer.
    func install(in engine: AVAudioEngine, source: AVAudioNode, format: AVAudioFormat) {
        // One reverb preset for every seat, varying only the wet/dry mix.
        // Swapping factory presets on a running unit risks an audible
        // discontinuity, and the low-pass is doing most of the distance work
        // anyway — so this stays fixed and glitch-free.
        reverb.loadFactoryPreset(.mediumRoom)

        eq.bands[0].filterType = .lowPass
        eq.bands[0].bypass = false
        eq.bands[1].filterType = .parametric
        eq.bands[1].frequency = 3_000
        eq.bands[1].bandwidth = 1.0
        eq.bands[1].bypass = false
        eq.bands[2].filterType = .lowShelf
        eq.bands[2].frequency = 200
        eq.bands[2].bypass = false

        engine.attach(eq)
        engine.attach(reverb)
        engine.attach(bleedMixer)
        engine.connect(source, to: eq, format: format)
        engine.connect(eq, to: reverb, format: format)
        engine.connect(reverb, to: engine.mainMixerNode, format: format)

        // Street bleed is generated, not recorded, and bypasses the room reverb —
        // it is already "outside", arriving through glass.
        let bleedFormat = AVAudioFormat(standardFormatWithSampleRate: format.sampleRate,
                                        channels: 2) ?? format
        let left = PinkNoise(seed: 0x1234_5678)
        let right = PinkNoise(seed: 0x9E37_79B9)
        let node = AVAudioSourceNode(format: bleedFormat) { _, _, frameCount, audioBufferList in
            let abl = UnsafeMutableAudioBufferListPointer(audioBufferList)
            for bufferIndex in 0..<abl.count {
                let buffer = abl[bufferIndex]
                guard let raw = buffer.mData else { continue }
                let samples = raw.assumingMemoryBound(to: Float.self)
                let generator = bufferIndex == 0 ? left : right
                for frame in 0..<Int(frameCount) {
                    samples[frame] = generator.next()
                }
            }
            return noErr
        }
        engine.attach(node)
        engine.connect(node, to: bleedMixer, format: bleedFormat)
        engine.connect(bleedMixer, to: engine.mainMixerNode, format: bleedFormat)
        bleedSource = node
    }

    /// Write a seat's parameters to the live nodes. Safe to call while playing.
    func apply(_ seat: Seat) {
        let room = seat.room
        eq.bands[0].frequency = room.lowPassHz
        eq.bands[1].gain = room.presenceDB
        eq.bands[2].gain = room.lowShelfDB
        eq.globalGain = room.gainDB
        reverb.wetDryMix = room.reverbWetDry
        bleedMixer.outputVolume = room.bleed
    }
}

// MARK: - Pink noise

/// Voss-McCartney pink noise with an xorshift PRNG and a one-pole low-pass, so
/// the result reads as distant traffic rather than hiss.
///
/// Everything is allocation-free and lock-free — no Swift arrays, no
/// `Float.random` (which can lock) — because `next()` is called from an
/// `AVAudioSourceNode` render block on the audio thread.
private final class PinkNoise: @unchecked Sendable {
    private static let rowCount = 16

    private let rows: UnsafeMutablePointer<Float>
    private var runningSum: Float = 0
    private var counter: UInt32 = 0
    private var rngState: UInt32
    private var lowPassed: Float = 0

    /// One-pole coefficient for a ~400 Hz corner at 48 kHz. Exact sample rate
    /// barely matters here — this is a rumble, not a filter under test.
    private let lowPassCoefficient: Float = 0.05

    init(seed: UInt32) {
        rngState = seed == 0 ? 1 : seed
        rows = .allocate(capacity: Self.rowCount)
        rows.initialize(repeating: 0, count: Self.rowCount)
    }

    deinit {
        rows.deinitialize(count: Self.rowCount)
        rows.deallocate()
    }

    private func nextWhite() -> Float {
        rngState ^= rngState << 13
        rngState ^= rngState >> 17
        rngState ^= rngState << 5
        return Float(Int32(bitPattern: rngState)) / Float(Int32.max)
    }

    func next() -> Float {
        counter = counter &+ 1
        // Voss-McCartney: the number of trailing zero bits picks which row
        // updates, so low rows change often and high rows rarely — that uneven
        // update rate is what tilts white noise into pink.
        let row = counter.trailingZeroBitCount
        if row < Self.rowCount {
            runningSum -= rows[row]
            let value = nextWhite()
            rows[row] = value
            runningSum += value
        }
        let pink = runningSum / Float(Self.rowCount)
        lowPassed += lowPassCoefficient * (pink - lowPassed)
        return lowPassed
    }
}
