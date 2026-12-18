import Foundation

// MARK: The Browser Tabs Scope

extension BrowsersPlugin {
    /// Enters a Scope listing every Browser Tab, for searching only tabs.
    static let browserTabs = Command(
        id: "browser-tabs", name: "Browser Tabs", icon: .symbol(name: "globe"),
        extraMatchFields: ["tabs", "safari", "chrome"], placeholder: "Search tabs…", kind: .entersScope
    )
}
