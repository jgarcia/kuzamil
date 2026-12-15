import Foundation

/// The System Plugin's outside dependency: the Mac itself. Each call says whether the system accepted it.
public protocol SystemPower: Sendable {
    func sleep() async -> Bool
    func restart() async -> Bool
    func shutDown() async -> Bool
    func logOut() async -> Bool
}

/// The built-in Plugin that sleeps, restarts, shuts down and logs out of the Mac.
public final class SystemPlugin: Plugin, @unchecked Sendable {
    public let id = "system"
    public let displayName = "System"
    public let description = "Sleep, restart, shut down and log out"
    public let answersAtRoot = false

    private static let sleep = Command(id: "sleep", name: "Sleep", icon: .symbol(name: "moon"), kind: .runsAtOnce)
    private static let restart = Command(
        id: "restart", name: "Restart", icon: .symbol(name: "restart"), extraMatchFields: ["reboot"], kind: .entersScope
    )
    private static let shutDown = Command(
        id: "shutDown", name: "Shut Down", icon: .symbol(name: "power"),
        extraMatchFields: ["shutdown", "power off"], kind: .entersScope
    )
    private static let logOut = Command(
        id: "logOut", name: "Log Out", icon: .symbol(name: "rectangle.portrait.and.arrow.right"),
        extraMatchFields: ["sign out"], kind: .entersScope
    )

    public let commands = [sleep, restart, shutDown, logOut]
    private let power: any SystemPower
    private let lock = NSLock()
    /// Sleep waits for the Launcher to be dismissed, so the Mac doesn't sleep with it on screen.
    private var sleepsOnDismiss = false

    public init(power: any SystemPower) {
        self.power = power
    }

    /// Inside a confirm Scope, its one Result whatever is typed: pre-ordered, so the Launcher doesn't
    /// filter it away. Nothing at the Root.
    public func results(for query: Query) -> AsyncStream<ResultBatch> {
        AsyncStream { continuation in
            if let command = commands.first(where: { $0.id == query.scope?.commandID }), command.kind == .entersScope {
                let confirm = Result(
                    id: command.id,
                    title: "\(command.name) Now",
                    subtitle: "Apps with unsaved changes can cancel",
                    icon: command.icon,
                    actions: .available(primary: Action(id: command.id, label: command.name))
                )
                continuation.yield(ResultBatch([confirm], isPreOrdered: true))
            }
            continuation.finish()
        }
    }

    /// Picking a confirm Scope's Result: does what it confirms. Apps with unsaved changes can still cancel.
    public func perform(_ result: Result, action: Action) async -> Outcome {
        let accepted: Bool
        switch action.id {
        case Self.restart.id: accepted = await power.restart()
        case Self.shutDown.id: accepted = await power.shutDown()
        case Self.logOut.id: accepted = await power.logOut()
        default: return .stayOpen
        }
        return accepted ? .dismiss : .failed
    }

    public func run(_ command: Command) async -> Outcome {
        guard command.id == Self.sleep.id else { return .stayOpen }
        lock.withLock { sleepsOnDismiss = true }
        return .dismiss
    }

    public func dismissed() async {
        let sleeps = lock.withLock {
            defer { sleepsOnDismiss = false }
            return sleepsOnDismiss
        }
        if sleeps { _ = await power.sleep() }
    }
}
