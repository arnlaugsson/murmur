// Assertions about murmur's data that a compiler can't make: that scenes are
// internally consistent, that seats are actually ordered from near to far, and
// that PlaybackState answers questions the way the UI assumes.
//
// Runs headless — no audio device, no window server, no network — so it's safe
// in CI, where neither of those exists.
//
//   swiftc -O murmur/Scene.swift murmur/RoomDSP.swift murmur/SceneStore.swift \
//          murmur/ScenePlayer.swift tools/check-invariants.swift -o /tmp/check
//   /tmp/check            # assert everything
//   /tmp/check --assets   # print "<url>\t<sha256>" for each scene, for CI to fetch
import Foundation


@main
struct CheckInvariants {
    static var failures: [String] = []

    static func expect(_ condition: Bool, _ message: String) {
        if condition {
            print("  ok   \(message)")
        } else {
            print("  FAIL \(message)")
            failures.append(message)
        }
    }

    static func main() {

    // `--assets` makes the digests compiled into Scene.swift the single source of
    // truth for the CI check, rather than repeating them in YAML.
    if CommandLine.arguments.contains("--assets") {
        for scene in Scene.allCases {
            print("\(scene.asset.url.absoluteString)\t\(scene.asset.sha256)")
        }
        exit(0)
    }

    print("Scenes")
    var filenames = Set<String>()
    for scene in Scene.allCases {
        let asset = scene.asset
        expect(filenames.insert(scene.filename).inserted,
               "\(scene.rawValue): filename '\(scene.filename)' is unique")
        expect(scene.asset.sha256.count == 64
               && scene.asset.sha256.allSatisfy { $0.isHexDigit && !$0.isUppercase },
               "\(scene.rawValue): digest is 64 lowercase hex characters")
        expect(asset.url.absoluteString.hasSuffix(scene.filename),
               "\(scene.rawValue): asset URL ends in its filename")
        expect(asset.url.scheme == "https", "\(scene.rawValue): asset URL is https")
        expect(!scene.detail.isEmpty, "\(scene.rawValue): has a description")
        expect(!scene.credit.recordist.isEmpty && !scene.credit.place.isEmpty,
               "\(scene.rawValue): credit names a place and a recordist")
        expect(scene.credit.source.scheme == "https", "\(scene.rawValue): credit source is https")
    }
    expect(Scene.allCases.contains(Scene.default), "the default scene is one of the cases")

    // Seats are declared near-to-far, and the whole design rests on that ordering:
    // distance reads as darker and wetter, not merely quieter.
    print("\nSeats, ordered near to far")
    let rooms = Seat.allCases.map(\.room)
    for (a, b) in zip(rooms, rooms.dropFirst()) {
        let i = rooms.firstIndex { $0.lowPassHz == a.lowPassHz } ?? 0
        let name = "\(Seat.allCases[i].rawValue) -> \(Seat.allCases[i + 1].rawValue)"
        expect(b.lowPassHz < a.lowPassHz, "\(name): low-pass corner drops")
        expect(b.reverbWetDry > a.reverbWetDry, "\(name): reverb rises")
        expect(b.gainDB <= a.gainDB, "\(name): level does not rise")
    }
    expect(rooms.dropLast().allSatisfy { $0.bleed == 0 },
           "street bleed is silent everywhere but the last seat")
    expect(rooms.last!.bleed > 0, "the last seat has audible street bleed")
    expect(Seat.allCases.contains(Seat.default), "the default seat is one of the cases")
    expect(Seat.allCases.allSatisfy { !$0.detail.isEmpty }, "every seat has a description")

    // The UI reads all of its state off this enum, so its answers matter.
    print("\nPlaybackState")
    let scene = Scene.default
    let other = Scene.allCases.first { $0 != scene }!
    expect(PlaybackState.idle.scene == nil, "idle concerns no scene")
    expect(!PlaybackState.idle.isPlaying, "idle is not playing")
    expect(!PlaybackState.idle.isEngaged(with: scene), "idle is not engaged")
    expect(PlaybackState.playing(scene).isPlaying, "playing is playing")
    expect(PlaybackState.playing(scene).isEngaged(with: scene), "playing is engaged with its scene")
    expect(!PlaybackState.playing(scene).isEngaged(with: other), "playing is not engaged with another")
    expect(PlaybackState.downloading(scene).isEngaged(with: scene), "downloading is engaged")
    expect(!PlaybackState.downloading(scene).isPlaying, "downloading is not yet playing")
    expect(PlaybackState.preparing(scene).isEngaged(with: scene), "preparing is engaged")
    // A failed scene must not be "engaged", or clicking it would stop rather than retry.
    expect(!PlaybackState.failed(scene, reason: "x").isEngaged(with: scene),
           "failed is NOT engaged, so clicking it retries instead of stopping")
    expect(PlaybackState.failed(scene, reason: "x").scene == scene,
           "failed still remembers which scene failed")

    // Unplugging headphones must not move the cafe to the laptop speakers — but
    // choosing a different output deliberately must not kill it either.
    print("\nOutput route")
    let phones = OutputDevice(id: 1, name: "AirPods", isBuiltInSpeaker: false)
    let speakers = OutputDevice(id: 2, name: "MacBook Air Speakers", isBuiltInSpeaker: true)
    let monitor = OutputDevice(id: 3, name: "PHL 325B1L", isBuiltInSpeaker: false)
    let jack = OutputDevice(id: 4, name: "External Headphones", isBuiltInSpeaker: false)

    expect(OutputRoute.change(from: phones, to: speakers, previousStillConnected: false)
           != .keepPlaying, "headphones unplugged: stop, don't fall back to the speakers")
    expect(OutputRoute.change(from: phones, to: speakers, previousStillConnected: true)
           != .keepPlaying, "headphones taken off but still connected: stop")
    expect(OutputRoute.change(from: phones, to: monitor, previousStillConnected: false)
           != .keepPlaying, "headphones unplugged, monitor takes over: stop")
    expect(OutputRoute.change(from: phones, to: monitor, previousStillConnected: true)
           == .keepPlaying, "switching to a monitor by hand: keep playing")
    expect(OutputRoute.change(from: speakers, to: phones, previousStillConnected: true)
           == .keepPlaying, "plugging headphones in: keep playing, follow them")
    expect(OutputRoute.change(from: speakers, to: jack, previousStillConnected: true)
           == .keepPlaying, "the headphone jack is not the speakers")
    expect(OutputRoute.change(from: phones, to: phones, previousStillConnected: true)
           == .keepPlaying, "a re-posted property that isn't a switch changes nothing")

    print("")
    if failures.isEmpty {
        print("all invariants hold")
    } else {
        print("\(failures.count) invariant(s) broken")
        exit(1)
    }
    }
}
