import AppKit

/// murmur is a menu bar item and nothing else — no windows, no scenes — so the
/// entry point is plain AppKit rather than a SwiftUI `App` with a scene it would
/// never show.
@main
struct Murmur {
    @MainActor
    static func main() {
        let delegate = AppDelegate()
        let app = NSApplication.shared
        // NSApplication holds its delegate weakly.
        app.delegate = delegate
        withExtendedLifetime(delegate) {
            app.run()
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var menuBar: MenuBarController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        menuBar = MenuBarController(player: .shared)
        if ScenePlayer.shouldResumeOnLaunch { ScenePlayer.shared.toggle() }
    }
}
