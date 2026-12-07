import Foundation

/// The Plugin that shows Rex sessions and tabs at the Root and jumps to them, and runs commands and
/// Claude in Rex through its Run in Rex and Ask Claude Commands. Local Rex only.
public final class RexPlugin: Plugin {
    public let id = "rex"
    public let displayName = "Rex"
    public let description = "Jump to Rex sessions and tabs"
    public let answersAtRoot = true

    public let commands = [runInRex, askClaude, pickSession, tabsOfSession, panesOfTab]

    private let runner: any RexRunner
    private let homeFolder: String
    private let bringRexToFront: @Sendable () async -> Void
    private let state = State()

    /// - Parameters:
    ///   - homeFolder: where a command runs when nothing gives it a working directory.
    ///   - bringRexToFront: activates the Rex app (an AppKit job, so the app supplies it).
    public init(
        runner: any RexRunner,
        homeFolder: String = NSHomeDirectory(),
        bringRexToFront: @escaping @Sendable () async -> Void = {}
    ) {
        self.runner = runner
        self.homeFolder = homeFolder
        self.bringRexToFront = bringRexToFront
    }

    /// Refreshes the snapshot once per summon; typing then filters it without running `rex` again.
    public func summoned() async {
        await state.refreshIfStale(using: runner)
    }

    public func dismissed() async {
        await state.markStale()
    }

    public func results(for query: Query) -> AsyncStream<ResultBatch> {
        let state = state
        let runner = runner
        return AsyncStream { continuation in
            let task = Task {
                let snapshot = await state.snapshot(using: runner)
                let results: [Result]
                if let scope = query.scope {
                    results = await Self.results(in: scope, text: query.text, snapshot: snapshot, state: state, runner: runner)
                } else {
                    let remoteControlOff = await state.remoteControlOff
                    results = Self.results(from: snapshot, remoteControlOff: remoteControlOff)
                }
                continuation.yield(ResultBatch(results))
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    public func perform(_ result: Result, action: Action) async -> Outcome {
        switch action.id {
        case Self.goToSession.id:
            return await goTo(result)
        case Self.showPanes.id:
            guard let target = await state.target(of: result.id), let tab = target.tab else { return .stayOpen }
            return .enterScope(ScopeTarget(
                pluginID: id, commandID: Self.panesOfTab.id,
                parameters: [Self.sessionParameter: target.session, Self.tabParameter: tab], parameterText: result.title
            ))
        case Self.showTabs.id:
            return .enterScope(ScopeTarget(
                pluginID: id, commandID: Self.tabsOfSession.id, parameters: [Self.sessionParameter: result.id],
                parameterText: result.title
            ))
        case Self.runInRexHere.id:
            guard let target = await state.target(of: result.id) else { return .stayOpen }
            var parameters = [Self.sessionParameter: target.session]
            parameters[Self.tabParameter] = target.tab
            return .enterScope(ScopeTarget(
                pluginID: id, commandID: Self.runInRex.id, parameters: parameters, parameterText: result.title
            ))
        case Self.runHere.id:
            guard let request = await state.request(for: Self.pickedRunID) else { return .stayOpen }
            return await openTab(in: result.id, tab: nil, cwd: request.cwd, Self.shell(request.command))
        default:
            guard let request = await state.request(for: result.id) else { return .stayOpen }
            return await run(request, action: action)
        }
    }

    /// ↩ selects the session in the Rex app (`do session.select`, which needs Remote Control), focuses
    /// the tab, fronts Rex and dismisses.
    private func goTo(_ result: Result) async -> Outcome {
        guard let target = await state.target(of: result.id) else { return .stayOpen }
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
    private func select(_ session: String) async throws(RexNotFound) -> Bool {
        let select = try await runner.run(["do", "session.select", "session_id=\(session)"])
        if select.exitCode == 0 {
            await state.setRemoteControlOff(false)
        } else if select.isRemoteControlOff {
            await state.setRemoteControlOff(true)
        }
        return select.exitCode == 0
    }

    // MARK: Run in Rex and Ask Claude

    private static let runInRex = Command(
        id: "run-in-rex", name: "Run in Rex", icon: .symbol(name: "apple.terminal"),
        placeholder: "Type a command…", parameters: [cwdParameter, sessionParameter, tabParameter], kind: .entersScope
    )
    private static let askClaude = Command(
        id: "ask-claude", name: "Ask Claude", icon: .symbol(name: "sparkles"),
        placeholder: "Ask Claude…", kind: .entersScope
    )
    /// Run in Rex's ⌥↩: a nested Scope where the user picks the session to run in.
    private static let pickSession = Command(
        id: "pick-session", name: "Pick Session", icon: .symbol(name: "rectangle.stack"),
        placeholder: "Pick a session…", parameters: [commandParameter, cwdParameter],
        appearsAtRoot: false, kind: .entersScope
    )
    private static let cwdParameter = "cwd"
    /// The session Run in Rex runs in, instead of the current one.
    private static let sessionParameter = "session"
    /// The tab of `session` whose focused pane Run in Rex works from, instead of the session's active tab.
    private static let tabParameter = "tab"
    private static let commandParameter = "command"

    private static let runInNewTab = Action(id: "run-tab", label: "Run in New Tab")
    private static let runInSplit = Action(id: "run-split", label: "Run in Split")
    private static let runInSession = Action(id: "run-session", label: "Run in Session…")
    private static let runHere = Action(id: "run-here", label: "Run Here")
    private static let askInNewTab = Action(id: "ask-tab", label: "Ask in New Tab")

    private static let runID = "run"
    private static let askID = "ask"
    /// Where the session picker keeps the command and working directory its Results run.
    private static let pickedRunID = "pick-session"

    /// What a Run in Rex or Ask Claude Result runs, kept by the Plugin until it's picked.
    struct Request: Sendable {
        var command: String
        var cwd: String?
        /// Where it runs: this session (else the current one), working from this tab's focused pane
        /// (else the session's active tab's).
        var session: String?
        var tab: String?
    }

    private static func results(
        in scope: ScopeTarget, text: String, snapshot: RexSnapshot?, state: State, runner: any RexRunner
    ) async -> [Result] {
        guard let snapshot else { return [notFoundResult] }
        let cwd = scope.parameters[cwdParameter]
        switch scope.commandID {
        case runInRex.id:
            guard !text.isEmpty else { return [] }
            let request = Request(
                command: text, cwd: cwd, session: scope.parameters[sessionParameter], tab: scope.parameters[tabParameter]
            )
            await state.setRequest(request, for: runID)
            return [Result(
                id: runID,
                title: "Run `\(text)`",
                icon: runInRex.icon,
                actions: .available(primary: runInNewTab, secondary: [.command: runInSplit, .option: runInSession])
            )]
        case pickSession.id:
            guard let command = scope.parameters[commandParameter] else { return [] }
            await state.setRequest(Request(command: command, cwd: cwd), for: pickedRunID)
            return snapshot.sessions.map { session in
                Result(
                    id: session.id,
                    title: session.label,
                    subtitle: "Run `\(command)` here",
                    icon: .symbol(name: "rectangle.stack"),
                    actions: .available(primary: runHere)
                )
            }
        case tabsOfSession.id:
            guard let session = snapshot.sessions.first(where: { $0.id == scope.parameters[sessionParameter] }) else { return [] }
            let info = await state.remoteControlOff ? [remoteControlOffResult] : []
            return info + session.tabs.map { tabResult($0, in: session) }
        case panesOfTab.id:
            guard let session = snapshot.sessions.first(where: { $0.id == scope.parameters[sessionParameter] }),
                  let tab = session.tabs.first(where: { $0.id == scope.parameters[tabParameter] })
            else { return [] }
            guard let panes = try? await RexSnapshot.loadPanes(of: tab, session: session.id, using: runner) else {
                return [notFoundResult]
            }
            await state.setPanes(panes.map(\.id), of: session.id)
            let info = await state.remoteControlOff ? [remoteControlOffResult] : []
            return info + zip(tab.panes, panes).map { ref, pane in paneResult(pane, label: ref.label) }
        case askClaude.id:
            guard !text.isEmpty else { return [] }
            await state.setRequest(Request(command: text, cwd: nil), for: askID)
            return [Result(id: askID, title: "Ask Claude “\(text)”", icon: askClaude.icon, actions: .available(primary: askInNewTab))]
        default:
            return []
        }
    }

    private func run(_ request: Request, action: Action) async -> Outcome {
        switch action.id {
        case Self.runInNewTab.id:
            return await openTab(in: request.session, tab: request.tab, cwd: request.cwd, Self.shell(request.command))
        case Self.runInSplit.id:
            return await split(request.command, cwd: request.cwd, session: request.session, tab: request.tab)
        case Self.runInSession.id:
            var parameters = [Self.commandParameter: request.command]
            parameters[Self.cwdParameter] = request.cwd
            return .enterScope(ScopeTarget(pluginID: id, commandID: Self.pickSession.id, parameters: parameters))
        case Self.askInNewTab.id:
            // Rex's `--interactive` reads ~/.zshrc, so `claude` is found where the user's terminals find it.
            return await openTab(in: nil, tab: nil, cwd: nil, ["--interactive", "--json", "--", "claude", request.command])
        default:
            return .stayOpen
        }
    }

    /// The zsh a typed command runs through: a login, interactive one, so ~/.zshrc's PATH and aliases
    /// apply, started directly so Rex doesn't wrap it in another shell. The tab stays open to read.
    private static func shell(_ command: String) -> [String] {
        ["--shell=none", "--keep-open", "--json", "--", "/bin/zsh", "-l", "-i", "-c", command]
    }

    /// Runs `rex run` (which opens a focused tab) in `sessionID`, or the current session, working in
    /// `cwd`, else the focused pane's cwd of `tabID` (or the session's active tab), else the home folder.
    /// Then shows the session in Rex, fronts Rex, and remembers the new tab and its session as picked.
    private func openTab(in sessionID: String?, tab tabID: String?, cwd: String?, _ tail: [String]) async -> Outcome {
        guard let (session, tab) = await target(session: sessionID, tab: tabID) else { return .stayOpen }
        let cwd = cwd ?? tab?.focusedPane?.cwd ?? homeFolder
        do {
            let output = try await runner.run(["run", "-s", session.id, "-c", cwd] + tail)
            guard output.exitCode == 0 else { return .failed }
            _ = try await select(session.id)
            await bringRexToFront()
            let opened = try? JSONDecoder().decode(RunJSON.self, from: Data(output.stdout.utf8))
            return .dismissRemembering((opened?.window_id.map { [$0] } ?? []) + [session.id])
        } catch {
            return .failed
        }
    }

    /// Splits the focused pane of `tabID` (or the active tab of `sessionID`, or of the current session)
    /// to the right and runs `command` there.
    private func split(_ command: String, cwd: String?, session sessionID: String?, tab tabID: String?) async -> Outcome {
        guard let (session, tab) = await target(session: sessionID, tab: tabID) else { return .stayOpen }
        let pane = tab?.focusedPane
        let cwd = cwd ?? pane?.cwd ?? homeFolder
        let anchor = pane.map { ["-b", $0.id] } ?? []
        do {
            let output = try await runner.run(
                ["split", "-s", session.id] + anchor + ["--split=right", "-c", cwd] + Self.shell(command)
            )
            guard output.exitCode == 0 else { return .failed }
            _ = try await select(session.id)
        } catch {
            return .failed
        }
        await bringRexToFront()
        return .dismiss
    }

    /// The session `sessionID` (else the current one) and its tab `tabID` (else its active tab), from the snapshot.
    private func target(session sessionID: String?, tab tabID: String?) async -> (RexSnapshot.Session, RexSnapshot.Tab?)? {
        guard let snapshot = await state.snapshot(using: runner),
              let session = sessionID.map({ id in snapshot.sessions.first { $0.id == id } }) ?? snapshot.currentSession
        else { return nil }
        return (session, tabID.flatMap { id in session.tabs.first { $0.id == id } } ?? session.activeTab)
    }

    /// What `rex run --json` prints, as far as Kuzamil reads it.
    private struct RunJSON: Decodable {
        var window_id: String?
    }

    // MARK: Root Results

    /// A session's ⌘↩: a Scope listing its tabs.
    private static let tabsOfSession = Command(
        id: "tabs", name: "Tabs", icon: .symbol(name: "rectangle.stack"), placeholder: "Search tabs…",
        parameters: [sessionParameter], appearsAtRoot: false, kind: .entersScope
    )
    /// A tab's ⌘↩: a Scope listing its panes.
    private static let panesOfTab = Command(
        id: "panes", name: "Panes", icon: .symbol(name: "rectangle.split.2x1"), placeholder: "Search panes…",
        parameters: [sessionParameter, tabParameter], appearsAtRoot: false, kind: .entersScope
    )

    private static let goToSession = Action(id: "go-to", label: "Go to Session")
    private static let goToTab = Action(id: "go-to", label: "Go to Tab")
    private static let showTabs = Action(id: "show-tabs", label: "Show Tabs")
    private static let showPanes = Action(id: "show-panes", label: "Show Panes")
    /// Shares ↩'s id on sessions and tabs: it selects the pane's session and focuses the pane.
    private static let focusPane = Action(id: "go-to", label: "Focus Pane")
    private static let runInRexHere = Action(id: "run-in-rex-here", label: "Run in Rex…")

    /// Every session followed by its tabs; the Launcher does the matching. Panes stay out of the Root.
    private static func results(from snapshot: RexSnapshot?, remoteControlOff: Bool) -> [Result] {
        guard let snapshot else { return [notFoundResult] }
        let info = remoteControlOff ? [remoteControlOffResult] : []
        return info + snapshot.sessions.flatMap { session in
            [sessionResult(session)] + session.tabs.map { tabResult($0, in: session) }
        }
    }

    private static let notFoundResult = Result(
        id: "rex-not-found",
        title: "Rex not found",
        subtitle: "Install Rex to see its sessions and tabs here",
        icon: .symbol(name: "exclamationmark.triangle"),
        actions: .informational
    )

    private static let remoteControlOffResult = Result(
        id: "remote-control-off",
        title: "Rex Remote Control is off",
        subtitle: "Turn on Remote Control in Rex Settings under General to jump to sessions and tabs",
        icon: .symbol(name: "exclamationmark.triangle"),
        actions: .informational
    )

    private static func sessionResult(_ session: RexSnapshot.Session) -> Result {
        let count = session.tabs.count
        return Result(
            id: session.id,
            title: session.label,
            subtitle: "Rex session · \(count) \(count == 1 ? "tab" : "tabs")",
            icon: .symbol(name: "rectangle.stack"),
            actions: .available(primary: goToSession, secondary: [.command: showTabs, .option: runInRexHere])
        )
    }

    private static func tabResult(_ tab: RexSnapshot.Tab, in session: RexSnapshot.Session) -> Result {
        let pane = tab.focusedPane
        let paneTitle = pane?.title
        let cwd = pane?.cwd.map { abbreviate($0, home: pane?.home) }
        return Result(
            id: tab.id,
            title: paneTitle ?? tab.label,
            subtitle: ([session.label] + (cwd.map { [$0] } ?? [])).joined(separator: " · "),
            icon: .symbol(name: "terminal"),
            // The focused pane's title is matched as the title itself.
            extraMatchFields: [session.label, tab.label],
            badge: pane?.programStatus.flatMap(claudeBadge),
            actions: .available(primary: goToTab, secondary: [.command: showPanes, .option: runInRexHere])
        )
    }

    private static func paneResult(_ pane: RexSnapshot.Pane, label: String) -> Result {
        Result(
            id: pane.id,
            title: pane.title ?? label,
            subtitle: pane.cwd.map { abbreviate($0, home: pane.home) },
            icon: .symbol(name: "rectangle.split.2x1"),
            actions: .available(primary: focusPane)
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

    private static func abbreviate(_ path: String, home: String?) -> String {
        guard let home, !home.isEmpty else { return path }
        if path == home { return "~" }
        if path.hasPrefix(home + "/") { return "~" + path.dropFirst(home.count) }
        return path
    }

    /// The latest snapshot, or the refresh producing it. Nil inside means `rex` wasn't found.
    private actor State {
        private var loading: Task<RexSnapshot?, Never>?
        /// Whether `loading` belongs to the current summon. A query can arrive before the summoned
        /// hook, so whichever comes first starts the refresh.
        private var isFresh = false
        /// Learnt when the Rex app refuses `session.select`; cleared when it accepts one.
        private(set) var remoteControlOff = false

        func refreshIfStale(using runner: any RexRunner) {
            guard !isFresh else { return }
            isFresh = true
            loading = Task { try? await RexSnapshot.load(using: runner) }
        }

        func markStale() {
            isFresh = false
        }

        func snapshot(using runner: any RexRunner) async -> RexSnapshot? {
            refreshIfStale(using: runner)
            return await loading?.value ?? nil
        }

        func setRemoteControlOff(_ off: Bool) {
            remoteControlOff = off
        }

        /// What each Run in Rex or Ask Claude Result last shown runs, by Result id.
        private var requests: [String: Request] = [:]

        func setRequest(_ request: Request, for resultID: String) {
            requests[resultID] = request
        }

        func request(for resultID: String) -> Request? {
            requests[resultID]
        }

        /// The panes last listed in a panes Scope, by session.
        private var panes: [String: [String]] = [:]

        func setPanes(_ paneIDs: [String], of session: String) {
            panes[session] = paneIDs
        }

        /// The session (and tab, for a tab; and pane, for a pane) a session, tab or pane Result stands
        /// for, from the latest snapshot.
        func target(of resultID: String) async -> (session: String, tab: String?, pane: String?)? {
            guard let snapshot = await loading?.value else { return nil }
            for session in snapshot.sessions {
                if session.id == resultID { return (session.id, nil, nil) }
                if let tab = session.tabs.first(where: { $0.id == resultID }) { return (session.id, tab.id, nil) }
                if panes[session.id]?.contains(resultID) == true { return (session.id, nil, resultID) }
            }
            return nil
        }
    }
}
