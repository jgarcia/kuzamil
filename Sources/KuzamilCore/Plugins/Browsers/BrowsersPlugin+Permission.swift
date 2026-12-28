import Foundation

// MARK: Permission to see a browser's tabs

extension BrowsersPlugin {
    /// ↩ on the Allow Result when macOS hasn't asked yet: brings up its Automation prompt.
    static let allow = Action(id: "allow", label: "Allow")
    /// ↩ on the Allow Result once the user has said no: macOS won't ask again, so the user changes it there.
    static let openAutomationSettings = Action(id: "open-automation-settings", label: "Open Automation Settings")

    /// The Result that lets the user allow Kuzamil to control a running browser it may not, so macOS
    /// never prompts by surprise. At the Root it shows only when the query matches it; in the Browser
    /// Tabs Scope it leads.
    static func allowResult(for read: BrowserRead) -> Result? {
        guard read.permission != .allowed else { return nil }
        let name = read.running.browser.displayName
        return Result(
            id: allowResultID(read.running.browser),
            title: "Allow Kuzamil to see \(name)'s tabs",
            icon: .fileIcon(path: read.running.appPath),
            extraMatchFields: [name, "tabs", "allow"],
            actions: .available(primary: read.permission == .denied ? openAutomationSettings : allow)
        )
    }

    /// What picking the Allow Result with `action` does, or nil if `action` isn't one of its. Either way the
    /// Launcher dismisses; once allowed, the next summon reads the browser's tabs.
    func performAllowing(_ result: Result, action: Action) async -> Outcome? {
        switch action.id {
        case Self.allow.id:
            guard let browser = Browser.supported.first(where: { Self.allowResultID($0) == result.id }) else { return .stayOpen }
            await adapter.requestPermission(for: browser)
            return .dismiss
        case Self.openAutomationSettings.id:
            await adapter.openAutomationSettings()
            return .dismiss
        default:
            return nil
        }
    }

    static func allowResultID(_ browser: Browser) -> String {
        "allow " + browser.bundleID
    }
}
