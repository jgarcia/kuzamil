import Foundation
import KuzamilCore
import os

/// Sleeps, restarts, shuts down and logs out by sending Apple's documented Apple Events to
/// `loginwindow` (Technical Q&A QA1134). Restart, shut down and log out quit apps the normal way, so an
/// app with unsaved changes can still cancel.
struct LoginWindowSystemPower: SystemPower {
    /// The Launcher's dismiss Reveal, plus a little, so the Mac doesn't sleep mid-Reveal.
    private static let dismissRevealDuration = Duration.seconds(LauncherWindowController.closeDuration) + .milliseconds(100)
    private static let log = Logger(subsystem: "kuzamil", category: "system")

    func sleep() async -> Bool {
        try? await Task.sleep(for: Self.dismissRevealDuration)
        return send("slep") // kAESleep
    }

    func restart() async -> Bool { send("rrst") } // kAERestart
    func shutDown() async -> Bool { send("shut") } // kAEShutDown
    func logOut() async -> Bool { send("rlgo") } // kAEReallyLogOut

    private func send(_ eventID: String) -> Bool {
        let loginWindow = NSAppleEventDescriptor(bundleIdentifier: "com.apple.loginwindow")
        let event = NSAppleEventDescriptor(
            eventClass: fourCharCode("aevt"), // kCoreEventClass
            eventID: fourCharCode(eventID),
            targetDescriptor: loginWindow,
            returnID: AEReturnID(kAutoGenerateReturnID),
            transactionID: AETransactionID(kAnyTransactionID)
        )
        do {
            _ = try event.sendEvent(options: [.noReply], timeout: TimeInterval(kAEDefaultTimeout))
            return true
        } catch {
            Self.log.error("loginwindow refused \(eventID, privacy: .public): \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    private func fourCharCode(_ code: String) -> FourCharCode {
        code.utf8.reduce(0) { $0 << 8 | FourCharCode($1) }
    }
}
