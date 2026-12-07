import Foundation

/// The Plugin that shows Rex sessions and tabs at the Root and jumps to them. Local Rex only.
public final class RexPlugin: Plugin {
    public let id = "rex"
    public let displayName = "Rex"
    public let description = "Jump to Rex sessions and tabs"
    public let answersAtRoot = true

    private let runner: any RexRunner
    private let state = State()

    public init(runner: any RexRunner) {
        self.runner = runner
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
                continuation.yield(ResultBatch(Self.results(from: snapshot)))
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    public func perform(_ result: Result, action: Action) async -> Outcome {
        .dismiss
    }

    private static let goToSession = Action(id: "go-to", label: "Go to Session")
    private static let goToTab = Action(id: "go-to", label: "Go to Tab")

    /// Every session followed by its tabs; the Launcher does the matching. Panes stay out of the Root.
    private static func results(from snapshot: RexSnapshot?) -> [Result] {
        guard let snapshot else { return [] }
        return snapshot.sessions.flatMap { session in
            [sessionResult(session)] + session.tabs.map { tabResult($0, in: session) }
        }
    }

    private static func sessionResult(_ session: RexSnapshot.Session) -> Result {
        let count = session.tabs.count
        return Result(
            id: session.id,
            title: session.label,
            subtitle: "Rex session · \(count) \(count == 1 ? "tab" : "tabs")",
            icon: .symbol(name: "rectangle.stack"),
            actions: .available(primary: goToSession)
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
            extraMatchFields: [session.label, tab.label] + (paneTitle.map { [$0] } ?? []),
            actions: .available(primary: goToTab)
        )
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
    }
}
