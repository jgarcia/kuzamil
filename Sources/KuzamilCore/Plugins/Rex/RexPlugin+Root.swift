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
            subtitle: subtitle("Rex session · \(count) \(count == 1 ? "tab" : "tabs")", on: session.host),
            icon: .symbol(name: "rectangle.stack"),
            extraMatchFields: session.host.map { [$0] } ?? [],
            actions: .available(primary: goToSession, secondary: secondary(showTabs, in: session))
        )
    }

    static func tabResult(_ tab: RexSnapshot.Tab, in session: RexSnapshot.Session) -> Result {
        let pane = tab.focusedPane
        let cwd = pane?.cwd.map { abbreviatingHome($0, home: pane?.home) }
        return Result(
            id: tab.id,
            title: pane?.title ?? tab.label,
            subtitle: subtitle(([session.label] + (cwd.map { [$0] } ?? [])).joined(separator: " · "), on: session.host),
            icon: .symbol(name: "terminal"),
            // The focused pane's title is matched as the title itself.
            extraMatchFields: (session.host.map { [$0] } ?? []) + [session.label, tab.label],
            badge: pane?.programStatus.flatMap(claudeBadge),
            actions: .available(primary: goToTab, secondary: secondary(showPanes, in: session))
        )
    }

    /// `subtitle`, after the label of the Host it's on, if any.
    static func subtitle(_ subtitle: String, on host: String?) -> String {
        host.map { "\($0) · \(subtitle)" } ?? subtitle
    }

    /// ⌘↩ shows `inside`; ⌥↩ is Run in Rex, which only runs locally.
    private static func secondary(_ inside: Action, in session: RexSnapshot.Session) -> [Modifier: Action] {
        session.host == nil ? [.command: inside, .option: runInRexHere] : [.command: inside]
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
        /// The Host the session lives on; nil for a local session.
        var host: String?
    }

    /// ↩ on a session, tab or pane: selects the session in the Rex app (`do session.select`, which needs
    /// Remote Control), focuses the tab or pane, fronts Rex and dismisses. A Host's session is selected
    /// through the Host, by this Mac's app client there.
    func goTo(_ result: Result) async -> Outcome {
        guard let target = await state.jumpTarget(of: result.id) else { return .stayOpen }
        let rex = rex(on: target.host)
        do {
            var app: String?
            if let host = target.host {
                app = try await thisMacsApp(on: host)
                guard app != nil else { return .failed }
            }
            guard try await select(target.session, using: rex, as: app) else { return .failed }
            if let focus = target.pane ?? target.tab {
                _ = try await rex.run(["focus", "-s", target.session, focus])
            }
        } catch {
            return .failed
        }
        await bringRexToFront()
        return .dismiss
    }

    /// The id `host` knows this Mac's Rex app by. Nothing links the app's client on this Mac's server to
    /// its client on the Host but its label, the Mac's name, which the app gives every server. When the
    /// app isn't connected to the Host, connects it, then waits a few seconds for it to show up there.
    private func thisMacsApp(on host: String) async throws(RexNotFound) -> String? {
        guard let label = try await appClients(using: runner).first?.label else { return nil }
        func lookUp() async throws(RexNotFound) -> String? {
            try await appClients(using: OnHost(runner: runner, host: host)).first { $0.label == label }?.id
        }
        if let app = try await lookUp() { return app }
        let connect = try await runner.run(["do", "client.host.connect", "host=\(host)"])
        await learnRemoteControl(from: connect)
        guard connect.exitCode == 0 else { return nil }
        for attempt in 0..<12 {
            if attempt > 0 { try? await Task.sleep(for: .milliseconds(250)) }
            if let app = try await lookUp() { return app }
        }
        return nil
    }

    private func appClients(using rex: any RexRunner) async throws(RexNotFound) -> [(id: String, label: String)] {
        let output = try await rex.run(["client", "ls", "--json"])
        guard output.exitCode == 0,
              let listed = try? JSONDecoder().decode(ClientsJSON.self, from: Data(output.stdout.utf8))
        else { return [] }
        return listed.clients.compactMap { client in
            guard client.info?.kind == "app", let label = client.info?.label else { return nil }
            return (client.client_id, label)
        }
    }

    /// Shows `session` in the Rex app, through `rex` and as the app client `client` (else the only one).
    func select(_ session: String, using rex: any RexRunner, as client: String? = nil) async throws(RexNotFound) -> Bool {
        let clientOption = client.map { ["-C", $0] } ?? []
        let select = try await rex.run(clientOption + ["do", "session.select", "session_id=\(session)"])
        await learnRemoteControl(from: select)
        return select.exitCode == 0
    }

    /// Learns from the Rex app's answer to an action that Remote Control is off, when it refuses for that
    /// reason, or on, when it accepts; other failures say nothing about it.
    private func learnRemoteControl(from output: RexOutput) async {
        if output.exitCode == 0 {
            await state.setRemoteControlOff(false)
        } else if output.isRemoteControlOff {
            await state.setRemoteControlOff(true)
        }
    }
}

/// What `rex client ls --json` prints, as far as Kuzamil reads it.
private struct ClientsJSON: Decodable {
    struct Client: Decodable {
        struct Info: Decodable {
            var kind: String?
            var label: String?
        }

        var client_id: String
        var info: Info?
    }

    var clients: [Client]
}
