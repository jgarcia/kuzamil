import AppKit
import KeyboardShortcuts
import KuzamilCore

extension KeyboardShortcuts.Name {
    static let toggleLauncher = Self("toggleLauncher", default: .init(.space, modifiers: [.option]))
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var controller: LauncherWindowController?
    private var launcher: Launcher?
    private var settings: SettingsWindowController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        installHiddenMenu(openSettings: (self, #selector(openSettings)))
        LaunchAtLogin.turnOnByDefaultOnFirstLaunch()
        let pluginSettings = PluginSettings()
        let history = PickHistory(file: PickHistory.defaultFile)
        let registry = PluginRegistry([
            AppsPlugin(catalog: SystemAppCatalog()),
            FilesPlugin(spotlight: SystemSpotlightQuery(), workspace: SystemFileWorkspace(), homeFolder: NSHomeDirectory()),
            RexPlugin(runner: ProcessRexRunner(), bringRexToFront: bringRexToFront),
            BrowsersPlugin(adapter: AppleEventsBrowserAdapter()),
            SystemPlugin(power: LoginWindowSystemPower()),
            KuzamilPlugin(app: SystemKuzamilApp { [weak self] in self?.settings?.show() }),
        ], settings: pluginSettings)
        settings = SettingsWindowController(registry: registry, pluginSettings: pluginSettings, history: history)
        let launcher = Launcher(registry: registry, history: history)
        self.launcher = launcher
        controller = LauncherWindowController(launcher: launcher)
        // Carbon hot keys under the hood: no Accessibility or Input Monitoring permission needed.
        KeyboardShortcuts.onKeyDown(for: .toggleLauncher) { [weak launcher] in
            launcher?.toggle()
        }
    }

    /// Reopening the app from Finder or Spotlight opens the settings window: with no Dock or menu
    /// bar icon, it's the only other way in.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openSettings()
        return false
    }

    /// ⌘, while the Launcher is open (and reopening the app): dismiss the Launcher, show settings.
    @objc func openSettings() {
        launcher?.dismiss()
        settings?.show()
    }
}

/// Brings the Rex app to the front (or launches it).
@Sendable
private func bringRexToFront() async {
    guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.superlogical.rex") else { return }
    let configuration = NSWorkspace.OpenConfiguration()
    configuration.activates = true
    _ = try? await NSWorkspace.shared.openApplication(at: url, configuration: configuration)
}

/// The app never shows a menu bar, but key equivalents still go through the main menu, so this
/// is what makes ⌘C, ⌘V and ⌘A work in the Launcher's text field, and ⌘, open settings.
@MainActor
private func installHiddenMenu(openSettings: (target: AnyObject, action: Selector)) {
    let main = NSMenu()
    let appItem = NSMenuItem()
    main.addItem(appItem)
    let appMenu = NSMenu()
    let settingsItem = appMenu.addItem(withTitle: "Settings…", action: openSettings.action, keyEquivalent: ",")
    settingsItem.target = openSettings.target
    appMenu.addItem(withTitle: "Quit Kuzamil", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    appItem.submenu = appMenu

    let editItem = NSMenuItem()
    main.addItem(editItem)
    let edit = NSMenu(title: "Edit")
    edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
    edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
    edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
    edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
    edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
    edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
    editItem.submenu = edit
    NSApp.mainMenu = main
}
