/// A Browser Tab to show: one per id, never from a private window.
public struct OpenBrowserTab: Hashable, Sendable {
    /// The browser's bundle id plus the URL without its `#fragment`, so pick history follows the page
    /// across a closed and reopened tab, and in-page anchors don't split it.
    public var id: String
    public var title: String
    public var url: String
    /// The copy picking it goes to.
    public var address: BrowserTabAddress

    /// The Browser Tabs in `windows` (frontmost first) of `browser`. Private windows are dropped first,
    /// so their tabs reach neither Results nor pick history. Tabs sharing an id collapse to the copy in
    /// the frontmost window, and within a window to its current tab if that is one of them.
    public static func list(in windows: [BrowserWindow], of browser: Browser) -> [OpenBrowserTab] {
        var tabs: [OpenBrowserTab] = []
        var positions: [String: Int] = [:]
        for window in windows where !window.isPrivate {
            var keptInThisWindow: Set<String> = []
            for (index, tab) in window.tabs.enumerated() {
                let found = OpenBrowserTab(
                    id: browser.bundleID + " " + withoutFragment(tab.url),
                    title: tab.title,
                    url: tab.url,
                    address: BrowserTabAddress(windowID: window.id, tabIndex: index, url: tab.url)
                )
                if let position = positions[found.id] {
                    // A later copy wins only if it's the current tab of the window that kept the first.
                    if keptInThisWindow.contains(found.id), index == window.currentTab { tabs[position] = found }
                } else {
                    positions[found.id] = tabs.count
                    keptInThisWindow.insert(found.id)
                    tabs.append(found)
                }
            }
        }
        return tabs
    }

    private static func withoutFragment(_ url: String) -> String {
        url.firstIndex(of: "#").map { String(url[..<$0]) } ?? url
    }
}
