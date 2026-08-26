import ServiceManagement
import SwiftUI

/// Everything you set once. The menu bar dropdown stays about listening.
struct SettingsView: View {
    private let player = ScenePlayer.shared

    @State private var launchAtLogin = LoginItem.isEnabled
    @State private var loginError: String?

    var body: some View {
        Form {
            startingUp
            updates
            about
        }
        .formStyle(.grouped)
        .frame(width: 480)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear { launchAtLogin = LoginItem.isEnabled }
    }

    // MARK: Starting up

    private var startingUp: some View {
        Section {
            Toggle("Launch murmur when you log in", isOn: Binding(
                get: { launchAtLogin },
                set: { setLaunchAtLogin($0) }))

            Toggle("Start playing as soon as murmur opens", isOn: Binding(
                get: { player.resumeOnLaunch },
                set: { player.resumeOnLaunch = $0 }))
        } header: {
            Text("Starting up")
        } footer: {
            if let loginError {
                Text(loginError)
                    .font(.callout)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Turn both on to have a cafe waiting when you sit down.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: Updates

    private var updates: some View {
        Section {
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Version")
                    Text(Self.version)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Check for updates…") {
                    NSWorkspace.shared.open(Self.releasesURL)
                }
            }
        } header: {
            Text("Updates")
        } footer: {
            Text("Opens Murmur's releases page. In-app updates would mean Sparkle, "
                 + "which needs a signed and notarised release pipeline first.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: About

    private var about: some View {
        Section {
            Text(markdown("Made by [arnlaugsson](https://github.com/arnlaugsson), "
                          + "inspired by [ruv-noise](https://github.com/jokull/ruv-noise)."))

            VStack(alignment: .leading, spacing: 8) {
                ForEach(Scene.allCases) { scene in
                    VStack(alignment: .leading, spacing: 1) {
                        Text(scene.rawValue)
                        Text(markdown("\(scene.credit.place) · recorded by "
                                      + "\(scene.credit.recordist) · \(scene.credit.licence) · "
                                      + "[Source](\(scene.credit.source.absoluteString))"))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        } header: {
            Text("About")
        }
    }

    /// Markdown parsed up front rather than relying on `Text`'s implicit
    /// `LocalizedStringKey` handling, which doesn't reliably pick up links built
    /// by interpolation.
    private func markdown(_ source: String) -> AttributedString {
        (try? AttributedString(markdown: source)) ?? AttributedString(source)
    }

    private static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
    }

    private static let releasesURL =
        URL(string: "https://github.com/arnlaugsson/murmur/releases/latest")!

    // MARK: Launch at login

    private func setLaunchAtLogin(_ enabled: Bool) {
        do {
            try LoginItem.setEnabled(enabled)
            loginError = nil
        } catch {
            // Registration genuinely can fail — most often for a build that isn't
            // in /Applications. Say so rather than leaving a toggle that silently
            // springs back.
            loginError = "macOS wouldn't register murmur as a login item: "
                       + error.localizedDescription
                       + " This usually means the app needs to be in /Applications."
        }
        launchAtLogin = LoginItem.isEnabled
    }
}

/// Launch-at-login state lives in the system, not in UserDefaults — so this reads
/// it back from `SMAppService` rather than caching an answer that could disagree
/// with System Settings.
private enum LoginItem {
    static var isEnabled: Bool { SMAppService.mainApp.status == .enabled }

    static func setEnabled(_ enabled: Bool) throws {
        if enabled {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
    }
}
