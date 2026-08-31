import CoreAudio
import Foundation

// MARK: - Device

/// An output device, reduced to the three things murmur needs in order to decide
/// whether to keep playing: which device it is, what to call it in a log line,
/// and whether it is the machine's own speakers.
struct OutputDevice: Equatable, Sendable {
    let id: AudioDeviceID
    let name: String
    /// The built-in *speakers* specifically. The headphone jack lives on the same
    /// built-in device and shares its transport type, so transport alone can't
    /// tell them apart — see `OutputRouteWatcher.describe`.
    let isBuiltInSpeaker: Bool
}

// MARK: - Decision

enum RouteChange: Equatable, Sendable {
    case keepPlaying
    case stop(reason: String)
}

/// The rule, in one place and with no CoreAudio in it, so it can be asserted
/// headlessly by `tools/check-invariants.swift`.
///
/// murmur is ambience, not a podcast — audio should follow you when you *choose*
/// a different output, and only give up when the thing you were listening on
/// stops being it. Two ways that happens:
///
/// 1. The device disappears — headphones unplugged, AirPods back in the case,
///    a USB interface pulled.
/// 2. The device is still there but macOS fell back to the built-in speakers,
///    which is what taking AirPods off your head does: on-head detection
///    switches the default output while Bluetooth stays connected.
///
/// Anything else — picking a monitor, plugging headphones *in* — keeps playing.
/// The one deliberate misfire is selecting the built-in speakers by hand while
/// headphones are still connected; that stops murmur, and costs one click to
/// start it again. Guessing wrong the other way means the cafe suddenly playing
/// out loud in a meeting, which is the bug this exists to fix.
enum OutputRoute {
    static func change(from previous: OutputDevice,
                       to current: OutputDevice,
                       previousStillConnected: Bool) -> RouteChange {
        // CoreAudio re-posts the property on changes that aren't a switch at all.
        guard previous.id != current.id else { return .keepPlaying }

        if !previousStillConnected {
            return .stop(reason: "\(previous.name) disconnected")
        }
        if current.isBuiltInSpeaker && !previous.isBuiltInSpeaker {
            return .stop(reason: "output fell back from \(previous.name) to \(current.name)")
        }
        return .keepPlaying
    }
}

// MARK: - Watcher

/// Watches the system's default output device and reports every change.
///
/// This is CoreAudio rather than `AVAudioEngine`: the engine renders through a
/// default-output unit that silently *follows* the default device, which is
/// precisely why murmur kept playing out of the speakers when the headphones
/// came off. There is no route-change notification to observe on macOS — no
/// `AVAudioSession` — so the hardware property is the signal.
@MainActor
final class OutputRouteWatcher {

    /// Four-char code for the headphone-jack data source. CoreAudio publishes no
    /// constant for it; the built-in device reports `'hdpn'` for the jack and
    /// `'ispk'` for the speakers.
    private static let headphoneJack: UInt32 = 0x6864_706E  // 'hdpn'

    private var listener: AudioObjectPropertyListenerBlock?

    private static var defaultOutputAddress: AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                   mScope: kAudioObjectPropertyScopeGlobal,
                                   mElement: kAudioObjectPropertyElementMain)
    }

    /// Begin reporting changes. Idempotent: calling it again keeps the first
    /// handler, so playback can start it without tracking whether it already has.
    func start(onChange: @escaping @MainActor (OutputDevice) -> Void) {
        guard listener == nil else { return }
        var address = Self.defaultOutputAddress
        let block: AudioObjectPropertyListenerBlock = { _, _ in
            // Registered against the main queue below, so this is main-actor work
            // arriving on the main thread.
            MainActor.assumeIsolated {
                guard let device = Self.current() else { return }
                onChange(device)
            }
        }
        let status = AudioObjectAddPropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject), &address, DispatchQueue.main, block)
        guard status == noErr else {
            NSLog("🔴 murmur: couldn't watch the output device (OSStatus \(status))")
            return
        }
        listener = block
    }

    func stop() {
        guard let block = listener else { return }
        var address = Self.defaultOutputAddress
        AudioObjectRemovePropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject), &address, DispatchQueue.main, block)
        listener = nil
    }

    deinit {
        // `stop()` is main-actor-isolated and deinit isn't, so unregister directly.
        guard let block = listener else { return }
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        AudioObjectRemovePropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject), &address, DispatchQueue.main, block)
    }

    // MARK: Reading the hardware

    /// The device the system is playing to right now.
    static func current() -> OutputDevice? {
        var address = defaultOutputAddress
        var id = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &id)
        guard status == noErr, id != kAudioObjectUnknown else { return nil }
        return describe(id)
    }

    /// Is this device still attached? A disconnected one vanishes from the
    /// hardware's device list, which is how "the headphones went away" is told
    /// apart from "the user picked something else".
    static func isConnected(_ id: AudioDeviceID) -> Bool {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var size = UInt32(0)
        guard AudioObjectGetPropertyDataSize(
            AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size) == noErr else { return false }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard !ids.isEmpty,
              AudioObjectGetPropertyData(
                AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &ids) == noErr
        else { return false }
        return ids.contains(id)
    }

    private static func describe(_ id: AudioDeviceID) -> OutputDevice {
        let builtIn = uint32(id, kAudioDevicePropertyTransportType) == kAudioDeviceTransportTypeBuiltIn
        // A built-in output that isn't the jack is the speakers. Phrased around
        // the jack rather than around `'ispk'` so a Mac that reports no data
        // source at all still reads as speakers, which is the safe answer.
        let jack = uint32(id, kAudioDevicePropertyDataSource,
                          scope: kAudioDevicePropertyScopeOutput) == headphoneJack
        return OutputDevice(id: id,
                            name: string(id, kAudioObjectPropertyName) ?? "the output device",
                            isBuiltInSpeaker: builtIn && !jack)
    }

    private static func uint32(_ id: AudioObjectID,
                               _ selector: AudioObjectPropertySelector,
                               scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> UInt32? {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: scope,
                                                 mElement: kAudioObjectPropertyElementMain)
        var value = UInt32(0)
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value
    }

    private static func string(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var address = AudioObjectPropertyAddress(mSelector: selector,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var value: CFString?
        var size = UInt32(MemoryLayout<CFString?>.size)
        let status = withUnsafeMutablePointer(to: &value) {
            AudioObjectGetPropertyData(id, &address, 0, nil, &size, $0)
        }
        guard status == noErr else { return nil }
        return value as String?
    }
}
