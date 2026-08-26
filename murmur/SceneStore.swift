import CryptoKit
import Foundation

/// Owns the on-disk scene cache: where a recording lives, whether the copy we
/// have is intact, and fetching it if it isn't.
actor SceneStore {

    enum StoreError: LocalizedError {
        case httpStatus(Int)
        case checksumMismatch(Scene)

        var errorDescription: String? {
            switch self {
            case .httpStatus(let code):
                return "The download failed (HTTP \(code))."
            case .checksumMismatch(let scene):
                return "The downloaded \(scene.rawValue) recording didn't match its checksum."
            }
        }
    }

    /// `~/Library/Containers/<bundle-id>/Data/Library/Application Support/Scenes`
    /// — inside the sandbox container, so no file-access entitlement is needed.
    nonisolated static func cacheDirectory() throws -> URL {
        let base = try FileManager.default.url(for: .applicationSupportDirectory,
                                               in: .userDomainMask,
                                               appropriateFor: nil,
                                               create: true)
        let directory = base.appendingPathComponent("Scenes", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    /// Resolve a playable local file, downloading and verifying if necessary.
    /// `onDownloadStart` fires only when a network fetch actually begins, so the
    /// UI can distinguish "checking the cache" from "pulling six megabytes".
    func localURL(for scene: Scene,
                  onDownloadStart: @escaping @Sendable () -> Void) async throws -> URL {
        let asset = scene.asset
        let destination = try Self.cacheDirectory().appendingPathComponent(scene.filename)

        if FileManager.default.fileExists(atPath: destination.path) {
            if try digest(of: destination) == asset.sha256.lowercased() {
                return destination
            }
            // Truncated, corrupted, or left over from an older prep of the same
            // scene — discard rather than fail, and fetch it again.
            NSLog("⚠️ murmur: cached \(scene.filename) failed its checksum, refetching")
            try? FileManager.default.removeItem(at: destination)
        }

        onDownloadStart()
        NSLog("🔊 murmur: downloading \(scene.rawValue) from \(asset.url.absoluteString)")
        let (temporary, response) = try await URLSession.shared.download(from: asset.url)

        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            try? FileManager.default.removeItem(at: temporary)
            throw StoreError.httpStatus(http.statusCode)
        }
        guard try digest(of: temporary) == asset.sha256.lowercased() else {
            try? FileManager.default.removeItem(at: temporary)
            throw StoreError.checksumMismatch(scene)
        }

        try? FileManager.default.removeItem(at: destination)
        try FileManager.default.moveItem(at: temporary, to: destination)
        return destination
    }

    /// Streamed so a long recording never lands in memory all at once.
    private func digest(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
