import Foundation

/// The Plugin that shows Rex sessions and tabs at the Root and jumps to them, and runs commands and
/// Claude in Rex through its Run in Rex and Ask Claude Commands. Local Rex only.
///
/// Split by concern: the Root Results and jumping (`RexPlugin+Root`), the tabs and panes Scopes
/// (`RexPlugin+Scopes`), and Run in Rex and Ask Claude (`RexPlugin+RunInRex`).
public final class RexPlugin: Plugin {
    /// The Plugin's id, for another Plugin handing off to it.
    public static let pluginID = "rex"
    /// Run in Rex's Command id, for another Plugin entering its Scope.
    public static let runInRexCommandID = "run-in-rex"
    /// The Run in Rex parameter naming the folder a command runs in.
    public static let workingDirectoryParameter = "cwd"

    public let id = pluginID
    public let displayName = "Rex"
    public let description = "Jump to Rex sessions and tabs"
    public let answersAtRoot = true

    public let commands = [runInRex, askClaude, pickSession, tabsOfSession, panesOfTab]

    let runner: any RexRunner
    let homeFolder: String
    let bringRexToFront: @Sendable () async -> Void
    let state = State()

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
        AsyncStream { continuation in
            let task = Task { [self] in
                let results: [Result]
                if let snapshot = await state.snapshot(using: runner) {
                    results = if let scope = query.scope {
                        await self.results(in: scope, text: query.text, snapshot: snapshot)
                    } else {
                        await rootResults(from: snapshot)
                    }
                } else {
                    results = [Self.notFoundResult]
                }
                continuation.yield(ResultBatch(results))
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func results(in scope: ScopeTarget, text: String, snapshot: RexSnapshot) async -> [Result] {
        switch scope.commandID {
        case Self.runInRex.id: await runInRexResults(text, at: RunTarget(scope.parameters))
        case Self.askClaude.id: await askClaudeResults(text)
        case Self.pickSession.id: await pickSessionResults(scope.parameters, snapshot: snapshot)
        case Self.tabsOfSession.id: await tabsResults(scope.parameters, snapshot: snapshot)
        case Self.panesOfTab.id: await panesResults(scope.parameters, snapshot: snapshot)
        default: []
        }
    }

    public func perform(_ result: Result, action: Action) async -> Outcome {
        switch action.id {
        case Self.goToSession.id, Self.goToTab.id, Self.focusPane.id:
            return await goTo(result)
        case Self.showTabs.id:
            return showTabs(of: result)
        case Self.showPanes.id:
            return await showPanes(of: result)
        case Self.runInRexHere.id:
            return await enterRunInRex(at: result)
        case Self.runInNewTab.id:
            guard let request = await state.request(for: result.id) else { return .stayOpen }
            return await openTab(at: request.target, Self.shell(request.command))
        case Self.runInSplit.id:
            guard let request = await state.request(for: result.id) else { return .stayOpen }
            return await split(request.command, at: request.target)
        case Self.runInSession.id:
            guard let request = await state.request(for: result.id) else { return .stayOpen }
            return pickSession(for: request)
        case Self.runHere.id:
            guard let request = await state.request(for: Self.pickedRunID) else { return .stayOpen }
            return await openTab(at: RunTarget(session: result.id, cwd: request.target.cwd), Self.shell(request.command))
        case Self.askInNewTab.id:
            guard let request = await state.request(for: result.id) else { return .stayOpen }
            return await askInNewTab(request.command)
        default:
            return .stayOpen
        }
    }

    /// The latest snapshot, or the refresh producing it. Nil inside means `rex` wasn't found.
    actor State {
        private var loading: Task<RexSnapshot?, Never>?
        /// Whether `loading` belongs to the current summon. A query can arrive before the summoned
        /// hook, so whichever comes first starts the refresh.
        private var isFresh = false
        /// Learnt when the Rex app refuses an action because Remote Control is off; cleared when it
        /// accepts one.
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

        /// What a session, tab or pane Result jumps to, from the latest snapshot.
        func jumpTarget(of resultID: String) async -> JumpTarget? {
            guard let snapshot = await loading?.value else { return nil }
            for session in snapshot.sessions {
                if session.id == resultID { return JumpTarget(session: session.id) }
                if let tab = session.tabs.first(where: { $0.id == resultID }) {
                    return JumpTarget(session: session.id, tab: tab.id)
                }
                if panes[session.id]?.contains(resultID) == true { return JumpTarget(session: session.id, pane: resultID) }
            }
            return nil
        }
    }
}
