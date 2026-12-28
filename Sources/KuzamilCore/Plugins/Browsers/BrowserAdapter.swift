import Foundation

/// A web browser the Browsers Plugin can list Browser Tabs from.
public struct Browser: Hashable, Sendable {
    /// How a browser is scripted over Apple Events.
    public enum Dialect: Hashable, Sendable {
        case safari
        case chromium
    }

    public var bundleID: String
    public var displayName: String
    public var dialect: Dialect

    public init(bundleID: String, displayName: String, dialect: Dialect) {
        self.bundleID = bundleID
        self.displayName = displayName
        self.dialect = dialect
    }

    public static let safari = Browser(bundleID: "com.apple.Safari", displayName: "Safari", dialect: .safari)
    public static let chrome = Browser(bundleID: "com.google.Chrome", displayName: "Chrome", dialect: .chromium)

    /// The browsers the Plugin reads, in this order. A browser scripted like one already here (a Chromium
    /// fork) is one more line.
    public static let supported = [safari, chrome]
}

/// A supported browser that is running, and where its app bundle is (for its icon).
public struct RunningBrowser: Hashable, Sendable {
    public var browser: Browser
    public var appPath: String

    public init(browser: Browser, appPath: String) {
        self.browser = browser
        self.appPath = appPath
    }
}

/// One of a browser's windows, as its scripting reports it.
public struct BrowserWindow: Hashable, Sendable {
    public struct Tab: Hashable, Sendable {
        public var title: String
        public var url: String

        public init(title: String, url: String) {
            self.title = title
            self.url = url
        }
    }

    /// The browser's own id for the window, which the adapter finds it by again.
    public var id: String
    /// A private (Safari) or incognito (Chromium) window. Safari's scripting can't tell, so its adapter
    /// reports false for every window.
    public var isPrivate: Bool
    /// In tab strip order.
    public var tabs: [Tab]
    /// The position in `tabs` of the window's selected tab.
    public var currentTab: Int?

    public init(id: String, isPrivate: Bool, tabs: [Tab], currentTab: Int?) {
        self.id = id
        self.isPrivate = isPrivate
        self.tabs = tabs
        self.currentTab = currentTab
    }
}

/// Where a tab was when the browser was read: enough for the adapter to find it again, or to tell it's gone.
public struct BrowserTabAddress: Hashable, Sendable {
    public var windowID: String
    /// The tab's position in its window's tab strip, from 0.
    public var tabIndex: Int
    public var url: String

    public init(windowID: String, tabIndex: Int, url: String) {
        self.windowID = windowID
        self.tabIndex = tabIndex
        self.url = url
    }

    /// The URL without its `#fragment` (the query string kept): the page the tab is on, whichever anchor.
    public var pageURL: String {
        url.firstIndex(of: "#").map { String(url[..<$0]) } ?? url
    }
}

/// Whether macOS lets Kuzamil control a browser over Apple Events (System Settings → Privacy & Security →
/// Automation).
public enum BrowserPermission: Hashable, Sendable {
    case allowed
    /// macOS hasn't asked the user yet, and would on Kuzamil's first Apple Event to the browser.
    case notYetAsked
    case denied
}

/// The Browsers Plugin's outside dependency: running browsers, read and driven over Apple Events.
public protocol BrowserAdapter: Sendable {
    /// Which of `browsers` are running. Never sends a browser an Apple Event, which would launch it.
    func runningBrowsers(among browsers: [Browser]) async -> [RunningBrowser]
    /// Whether Kuzamil may control the running browser, found out without prompting the user. Nil when
    /// macOS can't say (such as when the browser has just quit).
    func permission(for browser: Browser) async -> BrowserPermission?
    /// Asks macOS to ask the user to let Kuzamil control the browser (the Automation prompt).
    func requestPermission(for browser: Browser) async
    /// Opens System Settings → Privacy & Security → Automation.
    func openAutomationSettings() async
    /// The browser's windows, frontmost first. Throws when the browser can't be read.
    func windows(of browser: Browser) async throws -> [BrowserWindow]
    /// Selects the tab, raises and un-minimizes its window, and activates the browser. False if the tab
    /// has gone; throws if the browser couldn't be asked.
    func focus(_ tab: BrowserTabAddress, in browser: Browser) async throws -> Bool
    /// Opens `url` in a new tab of the browser, and activates it.
    func open(_ url: String, in browser: Browser) async
    /// Puts `text` on the clipboard.
    func copyToClipboard(_ text: String) async
}
