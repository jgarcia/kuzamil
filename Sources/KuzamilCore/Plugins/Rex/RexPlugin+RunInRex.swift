import Foundation

// MARK: Run in Rex and Ask Claude

extension RexPlugin {
    static let runInRex = Command(
        id: runInRexCommandID, name: "Run in Rex", icon: .symbol(name: "apple.terminal"),
        placeholder: "Type a command…", parameters: [workingDirectoryParameter, sessionParameter, tabParameter],
        kind: .entersScope
    )
    static let askClaude = Command(
        id: "ask-claude", name: "Ask Claude", icon: .symbol(name: "sparkles"),
        placeholder: "Ask Claude…", kind: .entersScope
    )
    /// Run in Rex's ⌥↩: a nested Scope where the user picks the session to run in.
    static let pickSession = Command(
        id: "pick-session", name: "Pick Session", icon: .symbol(name: "rectangle.stack"),
        placeholder: "Pick a session…", parameters: [commandParameter, workingDirectoryParameter],
        appearsAtRoot: false, kind: .entersScope
    )
    /// The session Run in Rex runs in, instead of the current one.
    static let sessionParameter = "session"
    /// The tab of `session` whose focused pane Run in Rex works from, instead of the session's active tab.
    static let tabParameter = "tab"
    static let commandParameter = "command"

    static let runInNewTab = Action(id: "run-tab", label: "Run in New Tab")
    static let runInSplit = Action(id: "run-split", label: "Run in Split")
    static let runInSession = Action(id: "run-session", label: "Run in Session…")
    static let runHere = Action(id: "run-here", label: "Run Here")
    static let askInNewTab = Action(id: "ask-tab", label: "Ask in New Tab")

    static let runID = "run"
    static let askID = "ask"
    /// Where the session picker keeps the command and working directory its Results run.
    static let pickedRunID = "pick-session"

    /// Where Run in Rex runs a command: in `session` (else the current one), working in `cwd`, else in
    /// the cwd of the focused pane of `tab` (else of the session's active tab), else in the home folder.
    struct RunTarget: Hashable, Sendable {
        var session: String?
        var tab: String?
        var cwd: String?

        init(session: String? = nil, tab: String? = nil, cwd: String? = nil) {
            self.session = session
            self.tab = tab
            self.cwd = cwd
        }

        /// From Run in Rex's Scope parameters.
        init(_ parameters: [String: String]) {
            self.init(
                session: parameters[RexPlugin.sessionParameter],
                tab: parameters[RexPlugin.tabParameter],
                cwd: parameters[RexPlugin.workingDirectoryParameter]
            )
        }

        /// As Run in Rex's Scope parameters.
        var parameters: [String: String] {
            var parameters: [String: String] = [:]
            parameters[RexPlugin.sessionParameter] = session
            parameters[RexPlugin.tabParameter] = tab
            parameters[RexPlugin.workingDirectoryParameter] = cwd
            return parameters
        }
    }

    /// What a Run in Rex or Ask Claude Result runs, and where, kept by the Plugin until it's picked.
    struct Request: Sendable {
        var command: String
        var target = RunTarget()
    }

    func runInRexResults(_ text: String, at target: RunTarget) async -> [Result] {
        guard !text.isEmpty else { return [] }
        await state.setRequest(Request(command: text, target: target), for: Self.runID)
        return [Result(
            id: Self.runID,
            title: "Run `\(text)`",
            icon: Self.runInRex.icon,
            actions: .available(primary: Self.runInNewTab, secondary: [.command: Self.runInSplit, .option: Self.runInSession])
        )]
    }

    func askClaudeResults(_ text: String) async -> [Result] {
        guard !text.isEmpty else { return [] }
        await state.setRequest(Request(command: text), for: Self.askID)
        return [Result(
            id: Self.askID, title: "Ask Claude “\(text)”", icon: Self.askClaude.icon,
            actions: .available(primary: Self.askInNewTab)
        )]
    }

    /// Every session, to run the picked command in.
    func pickSessionResults(_ parameters: [String: String], snapshot: RexSnapshot) async -> [Result] {
        guard let command = parameters[Self.commandParameter] else { return [] }
        let request = Request(command: command, target: RunTarget(cwd: parameters[Self.workingDirectoryParameter]))
        await state.setRequest(request, for: Self.pickedRunID)
        return snapshot.sessions.map { session in
            Result(
                id: session.id,
                title: session.label,
                subtitle: "Run `\(command)` here",
                icon: .symbol(name: "rectangle.stack"),
                actions: .available(primary: Self.runHere)
            )
        }
    }

    /// ⌥↩ on a session or tab: Run in Rex, targeting it.
    func enterRunInRex(at result: Result) async -> Outcome {
        guard let target = await state.jumpTarget(of: result.id) else { return .stayOpen }
        return .enterScope(ScopeTarget(
            pluginID: id, commandID: Self.runInRex.id,
            parameters: RunTarget(session: target.session, tab: target.tab).parameters, parameterText: result.title
        ))
    }

    /// Run in Rex's ⌥↩: the session picker, set up to run `request`'s command in its working directory.
    func pickSession(for request: Request) -> Outcome {
        var parameters = RunTarget(cwd: request.target.cwd).parameters
        parameters[Self.commandParameter] = request.command
        return .enterScope(ScopeTarget(pluginID: id, commandID: Self.pickSession.id, parameters: parameters))
    }

    func askInNewTab(_ prompt: String) async -> Outcome {
        // Rex's `--interactive` reads ~/.zshrc, so `claude` is found where the user's terminals find it.
        await openTab(at: RunTarget(), ["--interactive", "--json", "--", "claude", prompt])
    }

    /// The zsh a typed command runs through: a login, interactive one, so ~/.zshrc's PATH and aliases
    /// apply, started directly so Rex doesn't wrap it in another shell. The tab stays open to read.
    static func shell(_ command: String) -> [String] {
        ["--shell=none", "--keep-open", "--json", "--", "/bin/zsh", "-l", "-i", "-c", command]
    }

    /// Runs `rex run` (which opens a focused tab) at `target`, then shows the session in Rex, fronts
    /// Rex, and remembers the new tab and its session as picked.
    func openTab(at target: RunTarget, _ tail: [String]) async -> Outcome {
        guard let (session, tab) = await resolve(target) else { return .stayOpen }
        let cwd = target.cwd ?? tab?.focusedPane?.cwd ?? homeFolder
        do {
            let output = try await runner.run(["run", "-s", session.id, "-c", cwd] + tail)
            guard output.exitCode == 0 else { return .failed }
            _ = try await select(session.id, using: runner)
            await bringRexToFront()
            let opened = try? JSONDecoder().decode(RunJSON.self, from: Data(output.stdout.utf8))
            return .dismissRemembering((opened?.window_id.map { [$0] } ?? []) + [session.id])
        } catch {
            return .failed
        }
    }

    /// Splits the focused pane of `target`'s tab to the right and runs `command` there.
    func split(_ command: String, at target: RunTarget) async -> Outcome {
        guard let (session, tab) = await resolve(target) else { return .stayOpen }
        let pane = tab?.focusedPane
        let cwd = target.cwd ?? pane?.cwd ?? homeFolder
        let anchor = pane.map { ["-b", $0.id] } ?? []
        do {
            let output = try await runner.run(
                ["split", "-s", session.id] + anchor + ["--split=right", "-c", cwd] + Self.shell(command)
            )
            guard output.exitCode == 0 else { return .failed }
            _ = try await select(session.id, using: runner)
        } catch {
            return .failed
        }
        await bringRexToFront()
        return .dismiss
    }

    /// `target`'s session (else the current one) and tab (else the session's active tab), from the snapshot.
    private func resolve(_ target: RunTarget) async -> (RexSnapshot.Session, RexSnapshot.Tab?)? {
        guard let snapshot = await state.snapshot(),
              let session = target.session.map({ id in snapshot.sessions.first { $0.id == id } }) ?? snapshot.currentSession
        else { return nil }
        return (session, target.tab.flatMap { id in session.tabs.first { $0.id == id } } ?? session.activeTab)
    }

    /// What `rex run --json` prints, as far as Kuzamil reads it.
    private struct RunJSON: Decodable {
        var window_id: String?
    }
}
