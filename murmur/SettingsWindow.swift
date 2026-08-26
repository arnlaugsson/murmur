import AppKit
import SwiftUI

/// Owns the Settings window.
///
/// Built by hand rather than with SwiftUI's `Settings` scene: reaching that scene
/// from an LSUIElement app means firing the private-ish `showSettingsWindow:`
/// selector and hoping, which is exactly what silently did nothing before. An
/// `NSWindow` we create ourselves always opens.
@MainActor
final class SettingsWindowController {
    private var window: NSWindow?

    func show() {
        if window == nil { window = makeWindow() }
        // An accessory app isn't frontmost, so the window can't take focus until
        // the app is activated.
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    private func makeWindow() -> NSWindow {
        let hosting = NSHostingView(rootView: SettingsView())
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: hosting.fittingSize),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false)
        window.title = "Settings"
        window.contentView = hosting
        window.setContentSize(hosting.fittingSize)
        // Closing Settings must not tear the object down — it reopens.
        window.isReleasedWhenClosed = false
        // Centred once, on creation. Centring on every `show()` would drag the
        // window back from wherever you last put it.
        window.center()
        return window
    }
}
