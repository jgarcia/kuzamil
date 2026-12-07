import Foundation
import KuzamilCore

/// A scripted Plugin for driving the Launcher engine through the real Plugin protocol.
final class FakePlugin: Plugin, @unchecked Sendable {
    let id: String
    let displayName: String
    let description = "A fake Plugin"
    let canBeTurnedOff = true
    let answersAtRoot: Bool
    let commands: [Command]

    private let lock = NSLock()
    private var _respond: @Sendable (Query, AsyncStream<ResultBatch>.Continuation) -> Void
    private var _outcome: Outcome = .dismiss
    private var _performDelay: Duration = .zero
    private var _performed: [(resultID: String, actionID: String)] = []
    private var _ran: [String] = []
    private var _events: [String] = []
    private var _terminatedQueries: [String] = []

    /// Answers every query with one batch of `results`.
    init(id: String = "fake", answersAtRoot: Bool = true, results: [Result] = [], commands: [Command] = []) {
        self.id = id
        self.commands = commands
        self.displayName = id.capitalized
        self.answersAtRoot = answersAtRoot
        _respond = { _, c in
            c.yield(ResultBatch(results))
            c.finish()
        }
    }

    /// Replaces how the Plugin answers queries. The closure owns the continuation.
    func respond(_ f: @escaping @Sendable (Query, AsyncStream<ResultBatch>.Continuation) -> Void) {
        lock.withLock { _respond = f }
    }

    var outcome: Outcome {
        get { lock.withLock { _outcome } }
        set { lock.withLock { _outcome = newValue } }
    }

    /// How long `perform` takes before returning its outcome.
    var performDelay: Duration {
        get { lock.withLock { _performDelay } }
        set { lock.withLock { _performDelay = newValue } }
    }

    var performed: [(resultID: String, actionID: String)] { lock.withLock { _performed } }
    /// "summoned" / "dismissed", in order.
    var events: [String] { lock.withLock { _events } }
    /// Query texts whose streams were terminated (finished or cancelled).
    var terminatedQueries: [String] { lock.withLock { _terminatedQueries } }

    func results(for query: Query) -> AsyncStream<ResultBatch> {
        let respond = lock.withLock { _respond }
        return AsyncStream { c in
            c.onTermination = { [weak self] _ in
                guard let self else { return }
                self.lock.withLock { self._terminatedQueries.append(query.text) }
            }
            respond(query, c)
        }
    }

    func summoned() async { lock.withLock { _events.append("summoned") } }
    func dismissed() async { lock.withLock { _events.append("dismissed") } }

    func perform(_ result: Result, action: Action) async -> Outcome {
        let delay = lock.withLock {
            _performed.append((result.id, action.id))
            return _performDelay
        }
        try? await Task.sleep(for: delay)
        return outcome
    }

    /// Ids of the Commands this Plugin was asked to run, in order.
    var ran: [String] { lock.withLock { _ran } }

    func run(_ command: Command) async -> Outcome {
        lock.withLock { _ran.append(command.id) }
        return outcome
    }
}

func command(_ id: String, _ name: String, kind: Command.Kind = .runsAtOnce) -> Command {
    Command(id: id, name: name, icon: .symbol(name: "gear"), kind: kind)
}

/// A Result with a primary "open" Action.
func result(_ id: String, _ title: String? = nil, secondary: [Modifier: Action] = [:]) -> Result {
    Result(id: id, title: title ?? id, actions: .available(primary: Action(id: "open", label: "Open"), secondary: secondary))
}

func informational(_ id: String, _ title: String) -> Result {
    Result(id: id, title: title, actions: .informational)
}

/// A summoned Launcher inside the Scope of a Plugin that answers every query there with `results`,
/// showing them for the query "a". In a Scope, informational Results show (first) whatever the query.
@MainActor
func launcherInScope(_ results: [Result], outcome: Outcome = .stayOpen) async throws -> (Launcher, FakePlugin) {
    let scope = Command(id: "scope", name: "Scope", kind: .entersScope)
    let plugin = FakePlugin(id: "scoped", answersAtRoot: false, results: results, commands: [scope])
    plugin.outcome = outcome
    let launcher = Launcher(registry: PluginRegistry([plugin]))
    launcher.summon()
    launcher.setQuery("scope")
    try await eventually("Scope Command shown") { launcher.selectedResult?.command == scope }
    launcher.handle(.tab)
    try await eventually("Scope entered") { !launcher.breadcrumb.isEmpty }
    launcher.setQuery("a")
    try await eventually("Results shown") { !launcher.results.isEmpty }
    return (launcher, plugin)
}

struct TimedOut: Error, CustomStringConvertible {
    let description: String
}

/// Waits (on the main actor) until `condition` holds, failing after `timeout` seconds.
@MainActor
func eventually(
    _ what: String = "condition",
    timeout: Double = 2,
    _ condition: @MainActor () -> Bool
) async throws {
    let deadline = Date().addingTimeInterval(timeout)
    while !condition() {
        if Date() > deadline { throw TimedOut(description: "timed out waiting for \(what)") }
        try await Task.sleep(for: .milliseconds(5))
    }
}

/// Gives already-scheduled main-actor work a chance to run, for asserting that something did *not* happen.
@MainActor
func settle() async throws {
    try await Task.sleep(for: .milliseconds(50))
}

extension FakePlugin {
    /// Answers every query with `batches`, each sent after its delay (counted from the previous batch),
    /// then finishes, or never finishes if `finishes` is false.
    func streams(_ batches: [(after: Duration, results: [Result])], finishes: Bool = true) {
        respond { _, c in
            // Yielding after the Launcher cancels the stream is harmless: it's dropped, like a real late batch.
            Task {
                for batch in batches {
                    try await Task.sleep(for: batch.after)
                    c.yield(ResultBatch(batch.results))
                }
                if finishes { c.finish() }
            }
        }
    }
}
