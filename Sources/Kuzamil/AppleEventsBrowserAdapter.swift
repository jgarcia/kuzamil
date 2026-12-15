import AppKit
import KuzamilCore
import os

/// Reads and drives running browsers with the AppleScript in `SafariScripting`. Scripts run one at a
/// time on their own queue (`NSAppleScript` isn't safe to use from several threads at once), each giving
/// up after a couple of seconds so a hung browser can't hold the queue for long; the Plugin's own
/// deadline is much shorter. A focus can wait behind a hung read for those seconds.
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
        case .safari: return SafariScripting.windows(from: try await run(SafariScripting.readWindows(browser)))
        case .chromium: throw ScriptFailed(message: "Chromium browsers aren't supported yet")
        }
    }

    func focus(_ tab: BrowserTabAddress, in browser: Browser) async throws -> Bool {
        switch browser.dialect {
        case .safari:
            guard let script = SafariScripting.focus(tab, in: browser) else { return false }
            return try await run(script).booleanValue
        case .chromium: throw ScriptFailed(message: "Chromium browsers aren't supported yet")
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
}
