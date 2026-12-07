import AppKit
import KeyboardShortcuts
import KuzamilCore

extension KeyboardShortcuts.Name {
    static let toggleLauncher = Self("toggleLauncher", default: .init(.space, modifiers: [.option]))
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var controller: LauncherWindowController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        installHiddenEditMenu()
        let registry = PluginRegistry([
            AppsPlugin(catalog: SystemAppCatalog()),
            RexPlugin(runner: ProcessRexRunner(), bringRexToFront: bringRexToFront),
        ])
        let launcher = Launcher(registry: registry)
        controller = LauncherWindowController(launcher: launcher)
        // Carbon hot keys under the hood: no Accessibility or Input Monitoring permission needed.
        KeyboardShortcuts.onKeyDown(for: .toggleLauncher) { [weak launcher] in
            launcher?.toggle()
        }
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
/// is what makes ⌘C, ⌘V and ⌘A work in the Launcher's text field.
@MainActor
private func installHiddenEditMenu() {
    let main = NSMenu()
    let appItem = NSMenuItem()
    main.addItem(appItem)
    let appMenu = NSMenu()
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
