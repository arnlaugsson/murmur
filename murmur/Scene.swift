import Foundation

/// A cafe murmur can put you in. The rawValue is the display name, so adding one
/// is a case plus its `asset`.
///
/// Note this shadows SwiftUI's `Scene` protocol — deliberate, since "scene" is
/// the domain word here. `MurmurApp` spells its body type `some SwiftUI.Scene`.
enum Scene: String, CaseIterable, Identifiable, Sendable {
    case isleOfWight = "Isle of Wight"
    case saoPaulo = "São Paulo"
    case indianapolis = "Indianapolis"

    var id: String { rawValue }

    static let `default`: Scene = .isleOfWight

    /// What this room sounds like, in the recordist's own terms. Not shown in the
    /// menu — it read as clutter there — but kept as the clearest description of
    /// each cafe, and used in the README.
    var detail: String {
        switch self {
        case .isleOfWight:  return "Indistinct talk, rain outside"
        case .saoPaulo:     return "Busy chain cafe, steady hum"
        case .indianapolis: return "Dense and close, binaural"
        }
    }

    /// Filename inside the on-disk scene cache.
    var filename: String {
        switch self {
        case .isleOfWight:  return "isle-of-wight.m4a"
        case .saoPaulo:     return "sao-paulo.m4a"
        case .indianapolis: return "indianapolis.m4a"
        }
    }

    /// Where the recording is fetched from on first play, and the digest it must
    /// match.
    var asset: SceneAsset {
        SceneAsset(url: Self.assetBase.appending(path: filename), sha256: digest)
    }

    /// Loops are published as assets on a release rather than bundled, so the app
    /// download stays small and a scene can be replaced without shipping a build.
    private static let assetBase = URL(
        string: "https://github.com/arnlaugsson/murmur/releases/download/scenes-v1/")!

    /// SHA-256 of the prepped loop. Printed by `tools/prep-scene.sh`; re-prepping
    /// a scene produces a different digest, so this must be updated with it.
    private var digest: String {
        switch self {
        case .isleOfWight:
            return "de6541de396a4b7c8474fec5a7b63b8f7edb46909a545dcf0e85345df549bb37"
        case .saoPaulo:
            return "0fd83001020d6c41d1236569c6528ea260f8db26d787e95db1a0744fe30ea4db"
        case .indianapolis:
            return "166a9aae5fa726c0af938275e8b7b4e1bb06512c923a12c45685b1ead118ca63"
        }
    }
}

extension Scene {
    /// Where the recording came from. Lives next to the scene so the About
    /// section and `CREDITS.md` can't drift apart.
    var credit: SceneCredit {
        switch self {
        case .isleOfWight:
            return SceneCredit(place: "Newport, art centre cafe",
                               recordist: "bebrowed",
                               source: URL(string: "https://archive.org/details/aporee_20313_23631")!)
        case .saoPaulo:
            return SceneCredit(place: "Mooca, a chain cafe",
                               recordist: "pedroolivato",
                               source: URL(string: "https://archive.org/details/aporee_44077_50144")!)
        case .indianapolis:
            return SceneCredit(place: "Wayne, restaurant (binaural)",
                               recordist: "lawrencemedia",
                               source: URL(string: "https://archive.org/details/aporee_34660_39854")!)
        }
    }
}

struct SceneCredit: Sendable {
    let place: String
    /// aporee handle. Where that handle is an email address, only the local part.
    let recordist: String
    let source: URL
    /// Every scene shipped so far is public domain; kept per-scene so a future one
    /// under different terms can say so.
    var licence: String { "Public Domain Mark 1.0" }
}

/// A downloadable scene recording, pinned by digest.
struct SceneAsset: Sendable {
    let url: URL
    /// Lowercase hex SHA-256 of the file at `url`.
    let sha256: String
}
