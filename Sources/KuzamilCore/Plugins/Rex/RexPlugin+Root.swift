import Foundation

// MARK: Root Results and jumping

extension RexPlugin {
    static let goToSession = Action(id: "go-to-session", label: "Go to Session")
    static let goToTab = Action(id: "go-to-tab", label: "Go to Tab")
    static let showTabs = Action(id: "show-tabs", label: "Show Tabs")
    static let showPanes = Action(id: "show-panes", label: "Show Panes")
    static let runInRexHere = Action(id: "run-in-rex-here", label: "Run in Rex…")

    /// Every session followed by its tabs; the Launcher does the matching. Panes stay out of the Root.
    func rootResults(from snapshot: RexSnapshot) async -> [Result] {
        await remoteControlNote() + snapshot.sessions.flatMap { session in
            [Self.sessionResult(session)] + session.tabs.map { Self.tabResult($0, in: session) }
        }
    }

    /// The Remote Control off informational Result, if the Rex app last refused for that reason.
    func remoteControlNote() async -> [Result] {
        await state.remoteControlOff ? [Self.remoteControlOffResult] : []
    }

    static let notFoundResult = Result(
        id: "rex-not-found",
        title: "Rex not found",
        subtitle: "Install Rex to see its sessions and tabs here",
        icon: .symbol(name: "exclamationmark.triangle"),
        actions: .informational
    )

    static let remoteControlOffResult = Result(
        id: "remote-control-off",
        title: "Rex Remote Control is off",
        subtitle: "Turn on Remote Control in Rex Settings under General to jump to sessions and tabs",
        icon: .symbol(name: "exclamationmark.triangle"),
        actions: .informational
    )

    static func sessionResult(_ session: RexSnapshot.Session) -> Result {
        let count = session.tabs.count
        return Result(
            id: session.id,
            title: session.label,
            subtitle: "Rex session · \(count) \(count == 1 ? "tab" : "tabs")",
            icon: .symbol(name: "rectangle.stack"),
            actions: .available(primary: goToSession, secondary: [.command: showTabs, .option: runInRexHere])
        )
    }

    static func tabResult(_ tab: RexSnapshot.Tab, in session: RexSnapshot.Session) -> Result {
        let pane = tab.focusedPane
        let cwd = pane?.cwd.map { abbreviatingHome($0, home: pane?.home) }
        return Result(
            id: tab.id,
            title: pane?.title ?? tab.label,
            subtitle: ([session.label] + (cwd.map { [$0] } ?? [])).joined(separator: " · "),
            icon: .symbol(name: "terminal"),
            // The focused pane's title is matched as the title itself.
            extraMatchFields: [session.label, tab.label],
            badge: pane?.programStatus.flatMap(claudeBadge),
            actions: .available(primary: goToTab, secondary: [.command: showPanes, .option: runInRexHere])
        )
    }

    /// Claude's state, as Claude Code reports it through program status (OSC 7501).
    private static func claudeBadge(_ status: RexSnapshot.ProgramStatus) -> StateBadge? {
        guard status.app == "claude-code" else { return nil }
        switch status.state {
        case "working": return StateBadge(label: "working", tone: .working)
        case "blocked": return StateBadge(label: "blocked", tone: .blocked)
        case "done": return StateBadge(label: "done", tone: .done)
        default: return nil
        }
    }

    /// What a session, tab or pane Result jumps to: its session, and the tab or pane to focus in it.
    struct JumpTarget: Hashable, Sendable {
        var session: String
        var tab: String?
        var pane: String?
    }

    /// ↩ on a session, tab or pane: selects the session in the Rex app (`do session.select`, which needs
    /// Remote Control), focuses the tab or pane, fronts Rex and dismisses.
    func goTo(_ result: Result) async -> Outcome {
        guard let target = await state.jumpTarget(of: result.id) else { return .stayOpen }
        do {
            guard try await select(target.session) else { return .failed }
            if let focus = target.pane ?? target.tab {
                _ = try await runner.run(["focus", "-s", target.session, focus])
            }
        } catch {
            return .failed
        }
        await bringRexToFront()
        return .dismiss
    }

    /// Shows `session` in the Rex app. Learns that Remote Control is off when the app refuses for that
    /// reason, and that it's on when the app accepts; other failures say nothing about it.
    func select(_ session: String) async throws(RexNotFound) -> Bool {
        let select = try await runner.run(["do", "session.select", "session_id=\(session)"])
        if select.exitCode == 0 {
            await state.setRemoteControlOff(false)
        } else if select.isRemoteControlOff {
            await state.setRemoteControlOff(true)
        }
        return select.exitCode == 0
    }
}
