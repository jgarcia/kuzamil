import AppKit
import CoreServices
import KuzamilCore
import os

/// Reads and drives running browsers with the scripts in `SafariScripting` and `ChromiumScripting`.
///
/// Each read runs in its own `osascript` process, so browsers are read truly in parallel and a hung one
/// never holds up another: running `NSAppleScript` on several threads at once deadlocks now and then.
/// A read's process is killed when the Plugin stops waiting for it, or after a couple of seconds.
/// `osascript` is Kuzamil's child, so macOS still asks for and checks Kuzamil's Automation permission.
///
/// Focusing runs in process with `NSAppleScript`, one script at a time on a single queue, each giving up
/// after a couple of seconds.
final class AppleEventsBrowserAdapter: BrowserAdapter, @unchecked Sendable {
    private static let log = Logger(subsystem: "kuzamil", category: "browsers")
    private static let readTimeout: Duration = .seconds(2)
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

    /// Never prompts. Anything but an answer of allowed or denied (such as the browser having just quit)
    /// counts as not yet asked, so the user can still ask.
    func permission(for browser: Browser) async -> BrowserPermission {
        switch await Self.determinePermission(for: browser, askingIfNeeded: false) {
        case noErr: return .allowed
        case OSStatus(errAEEventNotPermitted): return .denied
        default: return .notYetAsked
        }
    }

    /// Shows the Automation prompt if macOS hasn't asked yet, and waits for the user's answer.
    func requestPermission(for browser: Browser) async {
        _ = await Self.determinePermission(for: browser, askingIfNeeded: true)
    }

    func openAutomationSettings() async {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") else { return }
        await MainActor.run { _ = NSWorkspace.shared.open(url) }
    }

    /// `AEDeterminePermissionToAutomateTarget` blocks (until the user answers, when asking), so it runs off
    /// the caller's thread.
    private static func determinePermission(for browser: Browser, askingIfNeeded: Bool) async -> OSStatus {
        await withCheckedContinuation { continuation in
            DispatchQueue.global().async {
                let target = NSAppleEventDescriptor(bundleIdentifier: browser.bundleID)
                let status = AEDeterminePermissionToAutomateTarget(target.aeDesc, typeWildCard, typeWildCard, askingIfNeeded)
                if status != noErr {
                    log.info("automation permission for \(browser.bundleID, privacy: .public): \(status)")
                }
                continuation.resume(returning: status)
            }
        }
    }

    func windows(of browser: Browser) async throws -> [BrowserWindow] {
        switch browser.dialect {
        case .safari: return try SafariScripting.windows(from: await read(SafariScripting.readWindows(browser)))
        case .chromium: return try ChromiumScripting.windows(from: await read(ChromiumScripting.readWindows(browser)))
        }
    }

    func focus(_ tab: BrowserTabAddress, in browser: Browser) async throws -> Bool {
        switch browser.dialect {
        case .safari:
            guard let script = SafariScripting.focus(tab, in: browser) else { return false }
            return try await run(script).booleanValue
        case .chromium:
            return try await run(ChromiumScripting.focus(tab, in: browser)).booleanValue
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

    func copyToClipboard(_ text: String) async {
        await MainActor.run {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        }
    }

    /// Runs a JavaScript for Automation `source` in its own `osascript` process and answers what it
    /// printed. Throws if it fails; kills it if the caller is cancelled or it outlasts `readTimeout`.
    private func read(_ source: String) async throws -> Data {
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/osascript")
        process.arguments = ["-l", "JavaScript", "-e", source]
        let stdout = Pipe()
        let stderr = Pipe()
        process.standardOutput = stdout
        process.standardError = stderr
        process.standardInput = FileHandle.nullDevice
        let timeout = Task {
            try await Task.sleep(for: Self.readTimeout)
            Self.stop(process)
        }
        defer { timeout.cancel() }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                do {
                    try process.run()
                } catch {
                    continuation.resume(throwing: error)
                    return
                }
                DispatchQueue.global().async {
                    // Read stderr alongside stdout so neither pipe can fill and stall the process.
                    nonisolated(unsafe) var errorData = Data()
                    let readingErrors = DispatchGroup()
                    DispatchQueue.global().async(group: readingErrors) {
                        errorData = stderr.fileHandleForReading.readDataToEndOfFile()
                    }
                    let data = stdout.fileHandleForReading.readDataToEndOfFile()
                    readingErrors.wait()
                    process.waitUntilExit()
                    if process.terminationStatus == 0 {
                        continuation.resume(returning: data)
                    } else {
                        let message = String(decoding: errorData, as: UTF8.self)
                        Self.log.error("browser read failed: \(message, privacy: .public)")
                        continuation.resume(throwing: ScriptFailed(message: message))
                    }
                }
            }
        } onCancel: {
            Self.stop(process)
        }
    }

    /// Kills `process` if it's running: `terminate()` raises on one that hasn't launched. Cancelled just
    /// before launch, a read runs on until `readTimeout` stops it.
    private static func stop(_ process: Process) {
        if process.isRunning { process.terminate() }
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
