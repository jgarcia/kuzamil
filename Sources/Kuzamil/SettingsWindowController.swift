import AppKit
import KeyboardShortcuts
import KuzamilCore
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

/// A Plugin's on/off switch, read from and written through PluginSettings, so the registry sees the
/// change on the next summon.
private struct PluginToggle: View {
    let plugin: SwitchablePlugin
    let settings: PluginSettings
    @State private var isOn: Bool

    init(plugin: SwitchablePlugin, settings: PluginSettings) {
        self.plugin = plugin
        self.settings = settings
        _isOn = State(initialValue: settings.isTurnedOn(plugin.id))
    }

    var body: some View {
        Toggle(isOn: $isOn) {
            Text(plugin.name)
            Text(plugin.description)
        }
        .onChange(of: isOn) { _, isOn in
            settings.setTurnedOn(plugin.id, isOn)
        }
    }
}
