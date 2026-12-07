import AppKit
import KuzamilCore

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
