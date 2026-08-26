import AppKit
import Observation

/// The dropdown, as a real `NSMenu` on a real `NSStatusItem`.
///
/// This is deliberately AppKit rather than SwiftUI's `MenuBarExtra`. A window-style
/// `MenuBarExtra` is a floating panel, and a panel doesn't hold the menu bar open:
/// in another app's fullscreen the bar retracts as soon as the pointer moves and
/// leaves the panel stranded. A tracking `NSMenu` keeps the bar revealed, the way
/// every other menu bar item behaves.
///
/// The `.menu` style of `MenuBarExtra` would fix that too but can't hold a slider.
/// `NSMenu` can — `NSMenuItem.view` takes any view — which is why this exists.
@MainActor
final class MenuBarController: NSObject, NSMenuDelegate {
    private let player: ScenePlayer
    private let statusItem: NSStatusItem
    private let menu = NSMenu()
    private let settings = SettingsWindowController()

    init(player: ScenePlayer) {
        self.player = player
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        super.init()
        menu.delegate = self
        statusItem.menu = menu
        statusItem.button?.toolTip = "murmur"
        refreshIcon()
        observeState()
    }

    // MARK: Icon

    /// `@Observable` → AppKit: re-arm the tracking each time it fires.
    private func observeState() {
        withObservationTracking {
            _ = player.state
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.refreshIcon()
                self.observeState()
            }
        }
    }

    private func refreshIcon() {
        let name = player.isAudible ? "cup.and.saucer.fill" : "cup.and.saucer"
        let image = NSImage(systemSymbolName: name, accessibilityDescription: "murmur")
        image?.isTemplate = true
        statusItem.button?.image = image
    }

    // MARK: Menu

    /// Rebuilt on every open. The menu is only on screen while tracking, and
    /// selecting an item closes it, so there's nothing to keep in sync live —
    /// except the volume slider, whose custom view keeps the menu open by itself.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        menu.addItem(.sectionHeader(title: "Currently playing"))
        menu.addItem(dimmedItem(statusLine))
        if case .failed = player.state {
            menu.addItem(actionItem("Try again", #selector(retry)))
        } else {
            // Picking a cafe below also starts and stops it, but that's a thing
            // you have to know. This is the obvious control.
            menu.addItem(actionItem(player.state.isPlaying ? "Stop" : "Play",
                                    #selector(togglePlayback)))
        }

        menu.addItem(.separator())
        menu.addItem(.sectionHeader(title: "Café"))
        for scene in Scene.allCases {
            // The checkmark is the play state: pick a cafe to play it, pick the
            // one that's playing to stop.
            let item = actionItem(scene.rawValue, #selector(selectScene(_:)))
            item.representedObject = scene
            item.state = mark(for: scene)
            menu.addItem(item)
        }

        menu.addItem(.separator())
        menu.addItem(.sectionHeader(title: "Seating"))
        for seat in Seat.allCases {
            let item = actionItem(seat.rawValue, #selector(selectSeat(_:)))
            item.representedObject = seat
            item.state = seat == player.seat ? .on : .off
            menu.addItem(item)
        }

        menu.addItem(.separator())
        menu.addItem(.sectionHeader(title: "Volume"))
        menu.addItem(volumeItem())

        // The last two groups are divided but unlabelled.
        menu.addItem(.separator())
        menu.addItem(actionItem("Settings…", #selector(openSettings), key: ","))

        menu.addItem(.separator())
        menu.addItem(actionItem("Quit", #selector(quit), key: "q"))
    }

    private var statusLine: String {
        switch player.state {
        case .idle:
            return "Nothing playing"
        case .preparing(let scene):
            return "\(scene.rawValue) — getting the room ready…"
        case .downloading(let scene):
            return "\(scene.rawValue) — downloading the recording…"
        case .playing(let scene):
            return "\(scene.rawValue) · \(player.seat.rawValue.lowercased())"
        case .failed(_, let reason):
            return wrap(reason)
        }
    }

    private func mark(for scene: Scene) -> NSControl.StateValue {
        switch player.state {
        case .playing(let s):                        return s == scene ? .on : .off
        // A dash rather than a tick while the room is still being fetched.
        case .preparing(let s), .downloading(let s): return s == scene ? .mixed : .off
        case .idle, .failed:                         return .off
        }
    }

    // MARK: Item builders

    private func actionItem(_ title: String, _ action: Selector, key: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        if !key.isEmpty { item.keyEquivalentModifierMask = [.command] }
        item.target = self
        return item
    }

    /// A line of explanation under the item it belongs to — RÚV Noise's trick for
    /// the fact that `NSMenuItem` has no subtitle.
    private func dimmedItem(_ text: String) -> NSMenuItem {
        let item = NSMenuItem()
        item.attributedTitle = NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
            .foregroundColor: NSColor.secondaryLabelColor,
        ])
        item.isEnabled = false
        item.indentationLevel = 1
        return item
    }

    private func volumeItem() -> NSMenuItem {
        let width: CGFloat = 232
        let container = NSView(frame: NSRect(x: 0, y: 0, width: width, height: 24))
        let slider = NSSlider(value: player.volume, minValue: 0, maxValue: 1,
                              target: self, action: #selector(volumeChanged(_:)))
        slider.isContinuous = true
        slider.controlSize = .small
        // Line the track up with the menu's text column rather than its edge.
        slider.frame = NSRect(x: 21, y: 2, width: width - 21 - 14, height: 20)
        container.addSubview(slider)
        let item = NSMenuItem()
        item.view = container
        return item
    }

    /// A failure reason can be a long filesystem path; left alone it would make
    /// the menu absurdly wide.
    private func wrap(_ text: String, width: Int = 46) -> String {
        var lines: [String] = []
        var line = ""
        for word in text.split(separator: " ") {
            if line.isEmpty {
                line = String(word)
            } else if line.count + 1 + word.count <= width {
                line += " " + word
            } else {
                lines.append(line)
                line = String(word)
            }
        }
        if !line.isEmpty { lines.append(line) }
        return lines.joined(separator: "\n")
    }

    // MARK: Actions

    @objc private func selectScene(_ sender: NSMenuItem) {
        guard let scene = sender.representedObject as? Scene else { return }
        player.select(scene)
    }

    @objc private func selectSeat(_ sender: NSMenuItem) {
        guard let seat = sender.representedObject as? Seat else { return }
        player.seat = seat
    }

    @objc private func volumeChanged(_ sender: NSSlider) {
        player.volume = sender.doubleValue
    }

    @objc private func openSettings() {
        settings.show()
    }

    @objc private func togglePlayback() {
        player.toggle()
    }

    @objc private func retry() {
        player.retry()
    }

    @objc private func quit() {
        player.stop()
        NSApplication.shared.terminate(nil)
    }
}
