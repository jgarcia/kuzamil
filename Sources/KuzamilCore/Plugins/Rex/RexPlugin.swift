import Foundation

/// The Plugin that shows Rex sessions and tabs at the Root and jumps to them, and runs commands and
/// Claude in Rex through its Run in Rex and Ask Claude Commands. The Root and the tabs and panes Scopes
/// also list the sessions of every Host `rex hosts` lists; running commands stays local.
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
    let state: State

    /// - Parameters:
    ///   - homeFolder: where a command runs when nothing gives it a working directory.
    ///   - bringRexToFront: activates the Rex app (an AppKit job, so the app supplies it).
    ///   - hostTimeout: how long a Host has to answer before its sessions are left out of this summon.
    public init(
        runner: any RexRunner,
        homeFolder: String = NSHomeDirectory(),
        bringRexToFront: @escaping @Sendable () async -> Void = {},
        hostTimeout: Duration = .seconds(2)
    ) {
        self.runner = runner
        self.homeFolder = homeFolder
        self.bringRexToFront = bringRexToFront
        state = State(runner: runner, hostTimeout: hostTimeout)
    }

    /// `rex`, aimed at `host` when there is one.
    func rex(on host: String?) -> any RexRunner {
        host.map { OnHost(runner: runner, host: $0) } ?? runner
    }

    /// Refreshes the snapshot once per summon; typing then filters it without running `rex` again.
    public func summoned() async {
        await state.refreshIfStale()
    }

    public func dismissed() async {
        await state.markStale()
    }

    /// At the Root, the local sessions and tabs come at once, then each Host's join them as it answers.
    public func results(for query: Query) -> AsyncStream<ResultBatch> {
        AsyncStream { continuation in
            let task = Task { [self] in
                guard let local = await state.snapshot() else {
                    continuation.yield(ResultBatch([Self.notFoundResult]))
                    continuation.finish()
                    return
                }
                if let scope = query.scope {
                    continuation.yield(ResultBatch(await results(in: scope, text: query.text, local: local)))
                } else {
                    continuation.yield(ResultBatch(await rootResults(from: local)))
                    for await snapshot in await state.withHosts(local) {
                        continuation.yield(ResultBatch(await rootResults(from: snapshot)))
                    }
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func results(in scope: ScopeTarget, text: String, local: RexSnapshot) async -> [Result] {
        let session = scope.parameters[Self.sessionParameter]
        switch scope.commandID {
        case Self.runInRex.id: return await runInRexResults(text, at: RunTarget(scope.parameters))
        case Self.askClaude.id: return await askClaudeResults(text)
        case Self.pickSession.id: return await pickSessionResults(scope.parameters, snapshot: local)
        case Self.tabsOfSession.id:
            return await tabsResults(scope.parameters, snapshot: state.snapshot(holding: session) ?? local)
        case Self.panesOfTab.id:
            return await panesResults(scope.parameters, snapshot: state.snapshot(holding: session) ?? local)
        default: return []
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

    /// The latest snapshots, or the refreshes producing them: the local one, and each Host's.
    actor State {
        private let runner: any RexRunner
        private let hostTimeout: Duration
        /// The local snapshot. Nil inside means `rex` wasn't found.
        private var loading: Task<RexSnapshot?, Never>?
        /// Each Host's snapshot, in `rex hosts` order. Nil inside means the Host didn't answer in time.
        private var hostsLoading: Task<[Task<RexSnapshot?, Never>], Never>?
        /// Whether the loading belongs to the current summon. A query can arrive before the summoned
        /// hook, so whichever comes first starts the refresh.
        private var isFresh = false
        /// Learnt when the Rex app refuses an action because Remote Control is off; cleared when it
        /// accepts one.
        private(set) var remoteControlOff = false

        init(runner: any RexRunner, hostTimeout: Duration) {
            self.runner = runner
            self.hostTimeout = hostTimeout
        }

        func refreshIfStale() {
            guard !isFresh else { return }
            isFresh = true
            let runner = runner, hostTimeout = hostTimeout
            loading = Task { try? await RexSnapshot.load(using: runner) }
            hostsLoading = Task {
                let hosts = await withDeadline(hostTimeout) { try? await RexSnapshot.hostLabels(using: runner) } ?? []
                return hosts.map { host in
                    Task { await RexSnapshot.load(onHost: host, using: runner, within: hostTimeout) }
                }
            }
        }

        func markStale() {
            isFresh = false
        }

        /// The local snapshot.
        func snapshot() async -> RexSnapshot? {
            refreshIfStale()
            return await loading?.value ?? nil
        }

        /// `local` joined by each Host's sessions as the Host answers, Hosts in `rex hosts` order.
        /// Hosts that don't answer in time are left out.
        func withHosts(_ local: RexSnapshot) async -> AsyncStream<RexSnapshot> {
            refreshIfStale()
            let hosts = await hostsLoading?.value ?? []
            return AsyncStream { continuation in
                let task = Task {
                    var answered = [RexSnapshot?](repeating: nil, count: hosts.count)
                    await withTaskGroup(of: (Int, RexSnapshot?).self) { group in
                        for (index, host) in hosts.enumerated() {
                            group.addTask { (index, await host.value) }
                        }
                        for await (index, snapshot) in group where snapshot != nil {
                            answered[index] = snapshot
                            continuation.yield(local.joining(answered.compactMap { $0 }))
                        }
                    }
                    continuation.finish()
                }
                continuation.onTermination = { _ in task.cancel() }
            }
        }

        /// The local snapshot joined by every Host that answers in time.
        func joinedByEveryHost() async -> RexSnapshot? {
            guard let local = await snapshot() else { return nil }
            var hosts: [RexSnapshot] = []
            for host in await hostsLoading?.value ?? [] {
                if let snapshot = await host.value { hosts.append(snapshot) }
            }
            return local.joining(hosts)
        }

        /// The local snapshot if it holds `session` (or no session is named), else `joinedByEveryHost()`, so a
        /// local session never waits on the Hosts.
        func snapshot(holding session: String?) async -> RexSnapshot? {
            let local = await snapshot()
            if session == nil || local?.sessions.contains(where: { $0.id == session }) == true { return local }
            return await joinedByEveryHost()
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
            if let local = await snapshot(), let target = jumpTarget(of: resultID, in: local) { return target }
            return await joinedByEveryHost().flatMap { jumpTarget(of: resultID, in: $0) }
        }

        private func jumpTarget(of resultID: String, in snapshot: RexSnapshot) -> JumpTarget? {
            for session in snapshot.sessions {
                let host = session.host
                if session.id == resultID { return JumpTarget(session: session.id, host: host) }
                if let tab = session.tabs.first(where: { $0.id == resultID }) {
                    return JumpTarget(session: session.id, tab: tab.id, host: host)
                }
                if panes[session.id]?.contains(resultID) == true {
                    return JumpTarget(session: session.id, pane: resultID, host: host)
                }
            }
            return nil
        }
    }
}
