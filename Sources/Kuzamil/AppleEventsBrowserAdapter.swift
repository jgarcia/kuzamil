import AppKit
import KuzamilCore
import os

/// Reads and drives running browsers with AppleScript. Scripts run one at a time on their own queue
/// (`NSAppleScript` isn't safe to use from several threads at once), each giving up after a couple of
/// seconds so a hung browser can't hold the queue for long; the Plugin's own deadline is much shorter.
final class AppleEventsBrowserAdapter: BrowserAdapter, @unchecked Sendable {
    private static let log = Logger(subsystem: "kuzamil", category: "browsers")
    private let queue = DispatchQueue(label: "kuzamil.browsers.applescript")

    struct ScriptFailed: Error {
        var message: String
    }

    /// Only the running-applications list, never an Apple Event, which would launch a browser.
    func runningBrowsers(among browsers: [Browser]) async -> [RunningBrowser] {
        await MainActor.run {
            let running = NSWorkspace.shared.runningApplications
            return browsers.compactMap { browser in
                guard let app = running.first(where: { $0.bundleIdentifier == browser.bundleID && !$0.isTerminated }),
                      let path = app.bundleURL?.path
                else { return nil }
                return RunningBrowser(browser: browser, appPath: path)
            }
        }
    }

    func windows(of browser: Browser) async throws -> [BrowserWindow] {
        switch browser.dialect {
        case .safari: return try Self.safariWindows(from: await run(Self.readSafari(browser)))
        case .chromium: throw ScriptFailed(message: "Chromium browsers aren't supported yet")
        }
    }

    func focus(_ tab: BrowserTabAddress, in browser: Browser) async -> Bool {
        guard browser.dialect == .safari, let windowID = Int(tab.windowID) else { return false }
        do {
            return try await run(Self.focusSafari(browser, windowID: windowID, tabNumber: tab.tabIndex + 1, url: tab.url))
                .booleanValue
        } catch {
            return false
        }
    }

    func open(_ url: String, in browser: Browser) async {
        guard let url = URL(string: url),
              let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: browser.bundleID)
        else { return }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        _ = try? await NSWorkspace.shared.open([url], withApplicationAt: app, configuration: configuration)
    }

    // MARK: Scripts

    /// Per window, frontmost first: its id, its current tab's number, and every tab's name and URL.
    /// Windows without tabs (such as Settings) fail the `try` and are skipped.
    private static func readSafari(_ browser: Browser) -> String {
        """
        tell application id \(quoted(browser.bundleID))
            with timeout of 2 seconds
                set out to {}
                repeat with w in windows
                    try
                        set end of out to {id of w, index of current tab of w, name of every tab of w, URL of every tab of w}
                    end try
                end repeat
                return out
            end timeout
        end tell
        """
    }

    /// Finds the tab where it was read, or else the first tab anywhere still on its URL; selects it,
    /// un-minimizes and raises its window, and activates Safari. False if no tab is on the URL.
    private static func focusSafari(_ browser: Browser, windowID: Int, tabNumber: Int, url: String) -> String {
        """
        tell application id \(quoted(browser.bundleID))
            with timeout of 2 seconds
                set u to \(quoted(url))
                set target to missing value
                try
                    set w to window id \(windowID)
                    if URL of tab \(tabNumber) of w is u then set target to tab \(tabNumber) of w
                end try
                if target is missing value then
                    repeat with candidate in windows
                        try
                            set found to (tabs of candidate whose URL is u)
                            if found is not {} then
                                set w to contents of candidate
                                set target to item 1 of found
                                exit repeat
                            end if
                        end try
                    end repeat
                end if
                if target is missing value then return false
                set current tab of w to target
                set miniaturized of w to false
                set index of w to 1
                activate
                return true
            end timeout
        end tell
        """
    }

    /// `text` as an AppleScript string literal.
    private static func quoted(_ text: String) -> String {
        "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    private func run(_ source: String) async throws -> NSAppleEventDescriptor {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                var error: NSDictionary?
                let result = NSAppleScript(source: source)?.executeAndReturnError(&error)
                if let result, error == nil {
                    continuation.resume(returning: result)
                } else {
                    let message = error?[NSAppleScript.errorMessage] as? String ?? "unknown error"
                    Self.log.error("browser script failed: \(message, privacy: .public)")
                    continuation.resume(throwing: ScriptFailed(message: message))
                }
            }
        }
    }

    // MARK: Reading the answer

    private static func safariWindows(from list: NSAppleEventDescriptor) -> [BrowserWindow] {
        items(of: list).compactMap { window in
            let fields = items(of: window)
            guard fields.count == 4 else { return nil }
            let names = items(of: fields[2]).map { $0.stringValue ?? "" }
            let urls = items(of: fields[3]).map { $0.stringValue ?? "" }
            return BrowserWindow(
                id: String(fields[0].int32Value),
                isPrivate: false, // Safari's scripting can't tell a private window apart
                tabs: zip(names, urls).map { BrowserWindow.Tab(title: $0, url: $1) },
                currentTab: Int(fields[1].int32Value) - 1
            )
        }
    }

    private static func items(of list: NSAppleEventDescriptor) -> [NSAppleEventDescriptor] {
        guard list.numberOfItems > 0 else { return [] }
        return (1...list.numberOfItems).compactMap { list.atIndex($0) }
    }
}
