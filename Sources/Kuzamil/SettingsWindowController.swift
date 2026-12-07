import AppKit
import KeyboardShortcuts
import KuzamilCore
import ServiceManagement
import SwiftUI

/// The one settings window: a General section and a Plugins section, no tabs. Changes are written
/// straight to UserDefaults (or the login items service) and the Launcher picks them up on its next summon.
@MainActor
final class SettingsWindowController {
    private let registry: PluginRegistry
    private let pluginSettings: PluginSettings
    private let history: PickHistory

    init(registry: PluginRegistry, pluginSettings: PluginSettings, history: PickHistory) {
        self.registry = registry
        self.pluginSettings = pluginSettings
        self.history = history
    }

    private lazy var window: NSWindow = {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 460, height: 420),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "Kuzamil Settings"
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: SettingsView(
            plugins: registry.switchable.map { SwitchablePlugin(id: $0.id, name: $0.displayName, description: $0.description) },
            pluginSettings: pluginSettings,
            history: history
        ))
        window.center()
        return window
    }()

    func show() {
        // An agent app has to activate itself, or the window opens behind the frontmost app.
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }
}

private struct SwitchablePlugin: Identifiable {
    let id: String
    let name: String
    let description: String
}

private struct SettingsView: View {
    let plugins: [SwitchablePlugin]
    let pluginSettings: PluginSettings
    let history: PickHistory

    @State private var launchesAtLogin = LaunchAtLogin.isEnabled
    @State private var confirmingClear = false

    var body: some View {
        Form {
            Section("General") {
                // Warns about shortcuts already taken by the system or the app's menu.
                KeyboardShortcuts.Recorder("Summon Kuzamil:", name: .toggleLauncher)
                Toggle("Launch at login", isOn: $launchesAtLogin)
                    .onChange(of: launchesAtLogin) { _, isOn in
                        LaunchAtLogin.isEnabled = isOn
                        launchesAtLogin = LaunchAtLogin.isEnabled
                    }
                LabeledContent("History") {
                    Button("Clear History…") { confirmingClear = true }
                }
            }
            Section("Plugins") {
                ForEach(plugins) { plugin in
                    PluginToggle(plugin: plugin, settings: pluginSettings)
                }
            }
        }
        .formStyle(.grouped)
        .confirmationDialog("Clear history?", isPresented: $confirmingClear) {
            Button("Clear History", role: .destructive) { history.clear() }
        } message: {
            Text("Kuzamil forgets every pick, so ranking starts over.")
        }
    }
}

private struct PluginToggle: View {
    let plugin: SwitchablePlugin
    @AppStorage private var isOn: Bool

    init(plugin: SwitchablePlugin, settings: PluginSettings) {
        self.plugin = plugin
        // The same key PluginSettings reads, so the registry sees the change on the next summon.
        _isOn = AppStorage(wrappedValue: true, PluginSettings.key(plugin.id))
    }

    var body: some View {
        Toggle(isOn: $isOn) {
            Text(plugin.name)
            Text(plugin.description)
        }
    }
}

/// Launching at login through the main-app login item service.
@MainActor
enum LaunchAtLogin {
    private static let didSetDefaultKey = "launchAtLogin.didSetDefault"

    static var isEnabled: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            do {
                if newValue { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            } catch {
                // Left as it was; the toggle re-reads the real status.
            }
        }
    }

    /// Turns launching at login on the first time the app launches; after that it's the user's choice.
    static func turnOnByDefaultOnFirstLaunch() {
        guard !UserDefaults.standard.bool(forKey: didSetDefaultKey) else { return }
        UserDefaults.standard.set(true, forKey: didSetDefaultKey)
        isEnabled = true
    }
}

/// What the Kuzamil Plugin asks of the running app.
struct SystemKuzamilApp: KuzamilApp {
    let showSettings: @MainActor @Sendable () -> Void

    func openSettings() async {
        await showSettings()
    }

    func quit() async {
        await NSApp.terminate(nil)
    }
}
