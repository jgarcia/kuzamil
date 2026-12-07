import AppKit
import KuzamilCore
import SwiftUI

/// The one settings window. A placeholder until the settings themselves are built.
@MainActor
final class SettingsWindowController {
    private lazy var window: NSWindow = {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 420, height: 240),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "Kuzamil Settings"
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: SettingsView())
        window.center()
        return window
    }()

    func show() {
        // An agent app has to activate itself, or the window opens behind the frontmost app.
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }
}

private struct SettingsView: View {
    var body: some View {
        Text("Settings are coming soon.")
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// What the Kuzamil Plugin asks of the running app.
struct SystemKuzamilApp: KuzamilApp {
    let settings: SettingsWindowController

    func openSettings() async {
        await settings.show()
    }

    func quit() async {
        await NSApp.terminate(nil)
    }
}
