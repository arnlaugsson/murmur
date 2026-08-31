import AVFoundation
import Foundation

// MARK: - State

/// The single source of truth for the UI. One enum with associated values rather
/// than a handful of booleans that can contradict each other.
enum PlaybackState: Equatable {
    case idle
    case preparing(Scene)
    case downloading(Scene)
    case playing(Scene)
    case failed(Scene, reason: String)

    /// The scene this state concerns, including the one that failed.
    var scene: Scene? {
        switch self {
        case .idle: return nil
        case .preparing(let scene), .downloading(let scene), .playing(let scene):
            return scene
        case .failed(let scene, _): return scene
        }
    }

    var isPlaying: Bool {
        if case .playing = self { return true }
        return false
    }

    /// True while a scene is on, or on its way. A failure is *not* engaged —
    /// tapping a failed scene should retry it, not stop it.
    func isEngaged(with scene: Scene) -> Bool {
        switch self {
        case .preparing(let s), .downloading(let s), .playing(let s): return s == scene
        case .idle, .failed: return false
        }
    }
}

// MARK: - Player

@MainActor
@Observable
final class ScenePlayer {

    private enum Keys {
        static let scene = "scene"
        static let volume = "volume"
        static let seat = "seat"
        static let resumeOnLaunch = "resumeOnLaunch"
    }

    private enum PlayerError: LocalizedError {
        case unreadable(String)

        var errorDescription: String? {
            switch self {
            case .unreadable(let detail): return "That recording couldn't be played: \(detail)"
            }
        }
    }

    /// The menu bar item lives in AppKit and the Settings window in SwiftUI;
    /// both need the same player, so there is one.
    static let shared = ScenePlayer()

    private(set) var state: PlaybackState = .idle

    /// The cafe most recently played. Resume-on-launch starts this one, and the
    /// panel's checkmark tracks it. Selection goes through `select(_:)`.
    private(set) var scene: Scene = Scene(rawValue: UserDefaults.standard.string(forKey: Keys.scene) ?? "")
        ?? .default {
        didSet { UserDefaults.standard.set(scene.rawValue, forKey: Keys.scene) }
    }

    var seat: Seat = Seat(rawValue: UserDefaults.standard.string(forKey: Keys.seat) ?? "")
        ?? .default {
        didSet {
            UserDefaults.standard.set(seat.rawValue, forKey: Keys.seat)
            room?.apply(seat)
        }
    }

    var volume: Double = UserDefaults.standard.object(forKey: Keys.volume) as? Double ?? 0.7 {
        didSet {
            UserDefaults.standard.set(volume, forKey: Keys.volume)
            engine?.mainMixerNode.outputVolume = Float(volume)
        }
    }

    var resumeOnLaunch: Bool = UserDefaults.standard.bool(forKey: Keys.resumeOnLaunch) {
        didSet { UserDefaults.standard.set(resumeOnLaunch, forKey: Keys.resumeOnLaunch) }
    }

    private let store = SceneStore()
    private var engine: AVAudioEngine?
    private var node: AVAudioPlayerNode?
    private var room: RoomDSP?
    private var file: AVAudioFile?
    private var startTask: Task<Void, Never>?

    private let route = OutputRouteWatcher()

    /// The device playback started on, so a later change can be judged against
    /// it. `nil` whenever nothing is playing.
    private var outputDevice: OutputDevice?

    /// Bumped on every stop, so a late scheduling callback from a previous
    /// playback can't re-arm the loop on an engine that's already gone.
    private var generation = 0

    /// Readable before the player exists, so launch can decide whether to
    /// start playing without touching main-actor state.
    nonisolated static var shouldResumeOnLaunch: Bool {
        UserDefaults.standard.bool(forKey: Keys.resumeOnLaunch)
    }

    /// Nonisolated so `MurmurApp` can build one in its own initializer. Every
    /// persisted value is read in its property initializer above, so there is
    /// nothing to do here.
    nonisolated init() {}

    // MARK: Intent

    func toggle() {
        if state.isEngaged(with: scene) { stop() } else { start(scene) }
    }

    /// Click a cafe to play it; click the one that's playing to stop. The
    /// checkmark in the panel *is* the play state — RÚV Noise's idiom, and the
    /// reason there's no separate Play button.
    func select(_ scene: Scene) {
        if state.isEngaged(with: scene) { stop(); return }
        self.scene = scene
        start(scene)
    }

    func retry() {
        start(state.scene ?? scene)
    }

    func stop() {
        generation += 1
        startTask?.cancel()
        startTask = nil
        teardown()
        state = .idle
    }

    /// True while sound is actually coming out, which during a scene change can
    /// still be the *previous* cafe — the new one may be mid-download. The menu
    /// bar icon follows this rather than `state.isPlaying`, so it doesn't blink
    /// to "stopped" while you can plainly still hear something.
    var isAudible: Bool { engine?.isRunning == true || state.isPlaying }

    /// Silence the engine and drop it, without touching `state`. Separate from
    /// `stop()` so a scene change can hold onto the audio it already has.
    private func teardown() {
        node?.stop()
        engine?.stop()
        node = nil
        engine = nil
        room = nil
        file = nil
        outputDevice = nil
    }

    // MARK: Output route

    /// Follow the audio out of the room when the headphones leave with you.
    ///
    /// The engine renders through a default-output unit, which follows the system
    /// default device on its own — so without this, unplugging headphones moves
    /// the cafe to the laptop speakers instead of ending it. `OutputRoute` holds
    /// the rule; this only supplies the two facts it needs.
    private func outputDeviceChanged(to current: OutputDevice) {
        guard let previous = outputDevice, engine != nil else { return }
        let change = OutputRoute.change(from: previous,
                                        to: current,
                                        previousStillConnected: OutputRouteWatcher.isConnected(previous.id))
        switch change {
        case .keepPlaying:
            outputDevice = current
        case .stop(let reason):
            NSLog("🎧 murmur: stopping — \(reason)")
            stop()
        }
    }

    // MARK: Playback

    private func start(_ scene: Scene) {
        // Cancel any pending start, but deliberately leave playback running: the
        // new recording may need fetching first, and a few more seconds of the
        // cafe you're already in beats several seconds of silence. `beginPlayback`
        // swaps the engine out once the file is actually on disk.
        generation += 1
        startTask?.cancel()
        state = .preparing(scene)
        let generation = self.generation
        startTask = Task { [weak self] in
            guard let self else { return }
            do {
                let url = try await self.store.localURL(for: scene) {
                    Task { @MainActor [weak self] in
                        guard let self, self.generation == generation else { return }
                        self.state = .downloading(scene)
                    }
                }
                guard self.generation == generation else { return }
                try self.beginPlayback(scene, fileURL: url)
            } catch is CancellationError {
                return
            } catch {
                guard self.generation == generation else { return }
                self.fail(scene, error)
            }
        }
    }

    private func beginPlayback(_ scene: Scene, fileURL: URL) throws {
        let audioFile: AVAudioFile
        do {
            audioFile = try AVAudioFile(forReading: fileURL)
        } catch {
            throw PlayerError.unreadable(error.localizedDescription)
        }
        guard audioFile.length > 0 else {
            throw PlayerError.unreadable("the file contains no audio")
        }

        // Only now that the file is known good does the previous cafe stop.
        teardown()

        let format = audioFile.processingFormat
        let engine = AVAudioEngine()
        let node = AVAudioPlayerNode()
        let room = RoomDSP()

        engine.attach(node)
        room.install(in: engine, source: node, format: format)
        room.apply(seat)
        engine.mainMixerNode.outputVolume = Float(volume)
        engine.prepare()
        try engine.start()

        self.engine = engine
        self.node = node
        self.room = room
        self.file = audioFile
        self.outputDevice = OutputRouteWatcher.current()
        route.start { [weak self] device in self?.outputDeviceChanged(to: device) }

        scheduleOpeningPass(audioFile, on: node)
        armLoop(audioFile, on: node)
        node.play()
        state = .playing(scene)
        NSLog("🎧 murmur: playing \(scene.rawValue) — \(seat.rawValue)")
    }

    /// Begin somewhere random, so relaunching doesn't replay the same tape.
    private func scheduleOpeningPass(_ file: AVAudioFile, on node: AVAudioPlayerNode) {
        let latest = max(1, AVAudioFramePosition(Double(file.length) * 0.9))
        let start = AVAudioFramePosition.random(in: 0..<latest)
        node.scheduleSegment(file,
                             startingFrame: start,
                             frameCount: AVAudioFrameCount(file.length - start),
                             at: nil,
                             completionCallbackType: .dataConsumed,
                             completionHandler: rearmHandler())
    }

    private func armLoop(_ file: AVAudioFile, on node: AVAudioPlayerNode) {
        node.scheduleFile(file,
                          at: nil,
                          completionCallbackType: .dataConsumed,
                          completionHandler: rearmHandler())
    }

    /// `.dataConsumed` fires when the player has finished *reading* a pass —
    /// shortly before it finishes playing it — so topping the queue up here keeps
    /// one full pass always in reserve and the loop never gaps. The recording's
    /// own tail is crossfaded over its head at prep time (see
    /// `tools/prep-scene.sh`), so wrapping back to frame 0 is seamless and needs
    /// no runtime crossfade.
    private func rearmHandler() -> @Sendable (AVAudioPlayerNodeCompletionCallbackType) -> Void {
        let generation = self.generation
        return { [weak self] _ in
            Task { @MainActor in
                guard let self, generation == self.generation,
                      let file = self.file, let node = self.node else { return }
                self.armLoop(file, on: node)
            }
        }
    }

    private func fail(_ scene: Scene, _ error: Error) {
        let reason = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        NSLog("🔴 murmur: \(scene.rawValue) failed — \(reason)")
        stop()
        state = .failed(scene, reason: reason)
    }
}
