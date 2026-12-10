import Foundation
import KuzamilCore

/// A scripted `rex`: answers each argv from a table and records every call.
final class FakeRexRunner: RexRunner, @unchecked Sendable {
    private let lock = NSLock()
    private var outputs: [[String]: RexOutput]
    private var _calls: [[String]] = []
    private let installed: Bool
    private var hanging: [[String]] = []
    private var afterCalls: [[String]: [([String], RexOutput)]] = [:]

    init(_ outputs: [[String]: RexOutput] = RexFixture.snapshot, installed: Bool = true) {
        self.outputs = outputs
        self.installed = installed
    }

    var calls: [[String]] { lock.withLock { _calls } }

    func answer(_ argv: [String], with output: RexOutput) {
        lock.withLock { outputs[argv] = output }
    }

    /// Answers `argv` with `output` from the time `trigger` is called on, as when a call changes what
    /// a later one sees.
    func answer(_ argv: [String], with output: RexOutput, after trigger: [String]) {
        lock.withLock { afterCalls[trigger, default: []].append((argv, output)) }
    }

    /// Calls starting with `prefix` don't answer until cancelled, like a Host that has gone away.
    func hang(_ prefix: [String]) {
        lock.withLock { hanging.append(prefix) }
    }

    func run(_ arguments: [String]) async throws(RexNotFound) -> RexOutput {
        guard installed else { throw RexNotFound() }
        if lock.withLock({ hanging.contains { arguments.starts(with: $0) } }) {
            try? await Task.sleep(for: .seconds(60))
            return RexOutput(stdout: "", exitCode: 1)
        }
        return lock.withLock {
            _calls.append(arguments)
            for (argv, output) in afterCalls.removeValue(forKey: arguments) ?? [] { outputs[argv] = output }
            return outputs[arguments] ?? RexOutput(stdout: "", exitCode: 1)
        }
    }
}

/// Counts how often the Rex Plugin brought Rex to the front.
final class FrontingRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var _count = 0
    var count: Int { lock.withLock { _count } }
    func record() { lock.withLock { _count += 1 } }
}

/// JSON recorded from `rex 0.1.0-preview.20`, trimmed to the fields that matter and reshaped into two
/// sessions: twilight-lagoon (a tab running Claude, and a plain shell tab) and api-server (one tab).
enum RexFixture {
    static let lagoon = "session:01a1eb39-6329-743d-8913-097f0ba94730"
    static let api = "session:01a25000-1111-7000-8000-000000000001"
    static let claudeTab = "window:01a236c4-fd6e-7d9c-8306-a3efd0ef4d49"
    static let claudeBlock = "block:01a236c4-fd52-760e-a815-f0556fa6982e"
    static let shellTab = "window:01a1eb39-6341-7641-a306-3a2f922ba9ab"
    static let shellBlock = "block:01a1eb39-6329-76be-aa1b-cfc9d8fe1e88"
    static let apiTab = "window:01a25000-2222-7000-8000-000000000002"
    static let apiBlock = "block:01a25000-3333-7000-8000-000000000003"

    static let ls = """
    {"sessions":[{"session_id":"\(lagoon)","label":"twilight-lagoon"},{"session_id":"\(api)","label":"api-server"}]}
    """

    /// `shownInApp`: whether the Rex app is attached to the session (the CLI asking is always attached).
    /// `morePanes`: blocks besides the focused one, by window id, each with its label.
    static func inspect(
        _ session: String, _ label: String, active: String, windows: [(id: String, label: String, block: String)],
        morePanes: [String: [(block: String, label: String)]] = [:], shownInApp: Bool = true
    ) -> String {
        func blockJSON(_ block: String, _ label: String) -> String {
            #"{"block_id":"\#(block)","label":"\#(label)","creator_name":"com.superlogical.terminal","flavor":"com.superlogical.terminal.shell","owner":"client:01a24230-62b4-7c0a-a1c5-f79954b5f938"}"#
        }
        let windowsJSON = windows.map { w in
            let blocks = ([blockJSON(w.block, "shell")] + (morePanes[w.id] ?? []).map { blockJSON($0.block, $0.label) })
                .joined(separator: ",")
            return """
            {"window_id":"\(w.id)","label":"\(w.label)","focused_block_id":"\(w.block)","layers":[{"layer_id":"layer:\(w.block.dropFirst(6))","kind":"tiled","bounds":[0,0,1,1],"layout":{"rect":[0,0,1,1],"block_id":"\(w.block)"},"blocks":[\(blocks)]}]}
            """
        }.joined(separator: ",")
        let app = #"{"client_id":"client:01a24230-62b4-7c0a-a1c5-f79954b5f938","info":{"kind":"app","platform":"macos","name":"Rex","version":"1.0.0"},"connection_state":"connected"}"#
        let cli = #"{"client_id":"client:01a25276-8b67-7ee4-87ce-dd01c1d9487e","info":{"kind":"cli","platform":"macos","name":"rex","version":"0.1.0-preview.20"},"connection_state":"connected"}"#
        let clients = (shownInApp ? [app, cli] : [cli]).joined(separator: ",")
        return """
        {"revision":84,"session_id":"\(session)","label":"\(label)","active_window_id":"\(active)","windows":[\(windowsJSON)],"clients":[\(clients)]}
        """
    }

    static func process(cwd: String?) -> String {
        let foreground = cwd.map {
            #""foreground":{"pid":30904,"user_id":501,"user":"me","name":"zsh","path":"/bin/zsh","argv0":"-zsh","cwd":"\#($0)"},"#
        } ?? ""
        return """
        {"last_exit":null,"child":{"pid":90885,"user_id":0,"user":"root","name":"login","path":"/usr/bin/login"},\(foreground)"ancestors":[],"home":"/Users/me"}
        """
    }

    static func title(_ title: String) -> String {
        #"{"title":"\#(title)","owner":{"pid":30904,"name":"zsh"}}"#
    }

    /// The pane's own record has no id; Claude's subagents add records with ids.
    static func claudeStatus(_ state: String) -> String {
        """
        {"records":[{"state":"\(state)","app":"claude-code","effective_app":"claude-code","updated_at":"2026-12-07T15:17:38.708159-06:00","owner":{"pid":30904,"name":"2.1.337"}},{"id":"a243bc2ba442805be","state":"idle","app":"claude-code","effective_app":"claude-code","title":"A subagent","updated_at":"2026-12-07T15:17:35.800219-06:00","owner":{"pid":30904,"name":"2.1.337"}}]}
        """
    }

    /// A second pane in the Claude tab, tailing a log.
    static let logsBlock = "block:01a236c4-fd52-760e-a815-0000000000aa"

    /// twilight-lagoon with the logs pane split off the Claude pane.
    static let inspectWithLogsPane = inspect(lagoon, "twilight-lagoon", active: claudeTab, windows: [
        (shellTab, "Window 922ba9ab", shellBlock),
        (claudeTab, "Window d0ef4d49", claudeBlock),
    ], morePanes: [claudeTab: [(logsBlock, "logs")]])

    static let newTab = "window:01a25300-4444-7000-8000-000000000004"
    static let newBlock = "block:01a25300-5555-7000-8000-000000000005"

    /// What `rex run --json` prints after opening a tab.
    static let ranInNewTab = #"{"window_id":"\#(newTab)","block_ids":["\#(newBlock)"]}"#
    /// What `rex split --json` prints: the new pane first, then the one it split.
    static let split = #"{"block_ids":["\#(newBlock)","\#(claudeBlock)"]}"#

    static let noStatus = #"{"records":[]}"#

    static func block(_ session: String, _ block: String, _ method: String) -> [String] {
        ["block", "call", "-s", session, "-b", block, method]
    }

    static func ok(_ stdout: String) -> RexOutput { RexOutput(stdout: stdout, exitCode: 0) }

    /// How Rex.app (recorded from 1.0.0) refuses a client action such as `session.select` while Remote
    /// Control is off.
    static let remoteControlOff = RexOutput(
        stdout: "",
        stderr: "Error: Rex.app is not accepting actions. Turn on Remote Control in its Settings under General.\n",
        exitCode: 1
    )

    /// What a summon calls, with `rex hosts` listing no Hosts.
    static let snapshotCalls: Set<[String]> = [
        ["hosts", "--json"],
        ["ls", "--json"],
        ["session", "inspect", lagoon, "--json"],
        ["session", "inspect", api, "--json"],
        block(lagoon, claudeBlock, "process"), block(lagoon, claudeBlock, "title"), block(lagoon, claudeBlock, "program_status"),
        block(lagoon, shellBlock, "process"), block(lagoon, shellBlock, "title"), block(lagoon, shellBlock, "program_status"),
        block(api, apiBlock, "process"), block(api, apiBlock, "title"), block(api, apiBlock, "program_status"),
    ]

    static var snapshot: [[String]: RexOutput] {
        [
            ["ls", "--json"]: ok(ls),
            ["session", "inspect", lagoon, "--json"]: ok(inspect(lagoon, "twilight-lagoon", active: claudeTab, windows: [
                (shellTab, "Window 922ba9ab", shellBlock),
                (claudeTab, "Window d0ef4d49", claudeBlock),
            ])),
            ["session", "inspect", api, "--json"]: ok(inspect(api, "api-server", active: apiTab, windows: [
                (apiTab, "Window 00000002", apiBlock),
            ], shownInApp: false)),
            block(lagoon, claudeBlock, "process"): ok(process(cwd: "/Users/me/Code/kuzamil")),
            block(lagoon, claudeBlock, "title"): ok(title("Implement the Rex Plugin")),
            block(lagoon, claudeBlock, "program_status"): ok(claudeStatus("working")),
            block(lagoon, shellBlock, "process"): ok(process(cwd: "/Users/me")),
            block(lagoon, shellBlock, "title"): ok(title("")),
            block(lagoon, shellBlock, "program_status"): ok(noStatus),
            block(api, apiBlock, "process"): ok(process(cwd: "/tmp/api")),
            block(api, apiBlock, "title"): ok(title("npm run dev")),
            block(api, apiBlock, "program_status"): ok(noStatus),
        ]
    }
}

/// A Host, gallifrey, with one session (shy-hollow) of one tab, and the `rex` answers that list it.
/// Every call to a Host goes through `rex -S <label>`.
enum RexHostFixture {
    typealias F = RexFixture

    static let host = "gallifrey"
    static let hollow = "session:01a241a1-4138-71d3-8914-1b1d8ad3a080"
    static let hollowTab = "window:01a241a1-4148-77bf-9d12-30ca7a461781"
    static let hollowBlock = "block:01a241a1-4148-77bf-9d12-0000000000b1"

    static let hosts = #"""
    {"home":{"label":"","endpoint":"unix:///Users/me/Library/Application%20Support/rex/server.sock","this_machine":true,"reached":true},"hosts":[{"host":{"endpoints":["ssh://gallifrey"],"icon":"globe","id":"host:d54ce67b-e30c-41f1-9380-d71fc56a5a3b","label":"gallifrey","updated_at":"2026-11-17T16:29:24.376325Z"},"from":"home","held":false}],"warnings":[]}
    """#

    static func on(_ argv: [String], host: String = host) -> [String] { ["-S", host] + argv }

    /// This Mac's Rex app, as a server lists it. The app labels its client with the Mac's name on every
    /// server it connects to.
    static let thisMacsAppOnHost = "client:01a2606f-ea34-7eb3-9302-b083adec6505"

    static func app(_ id: String, _ label: String) -> String {
        #"{"client_id":"\#(id)","info":{"kind":"app","platform":"macos","name":"Rex","version":"1.0.0","label":"\#(label)"},"connection_state":"connected"}"#
    }

    static let cli = #"{"client_id":"client:01a2609d-9311-7b12-b152-921e1652c0b1","connection_state":"connected"}"#

    static func clients(_ clients: String...) -> RexOutput { F.ok(#"{"clients":[\#(clients.joined(separator: ","))]}"#) }

    static let localClients = clients(app("client:01a24230-62b4-7c0a-a1c5-f79954b5f938", "My MacBook"), cli)
    /// gallifrey with another Mac's app and this Mac's app connected.
    static let hostClients = clients(
        app("client:01a25f5a-deee-76ce-8fc1-318f8461c7ba", "Mac mini"), app(thisMacsAppOnHost, "My MacBook"), cli
    )

    static func select(_ session: String) -> [String] {
        on(["-C", thisMacsAppOnHost, "do", "session.select", "session_id=\(session)"])
    }

    /// The local snapshot, `rex hosts` listing gallifrey, and gallifrey's snapshot.
    static var snapshot: [[String]: RexOutput] {
        F.snapshot.merging([
            ["hosts", "--json"]: F.ok(hosts),
            on(["ls", "--json"]): F.ok(#"{"sessions":[{"session_id":"\#(hollow)","label":"shy-hollow"}]}"#),
            on(["session", "inspect", hollow, "--json"]): F.ok(F.inspect(hollow, "shy-hollow", active: hollowTab, windows: [
                (hollowTab, "Window 7a461781", hollowBlock),
            ])),
            on(F.block(hollow, hollowBlock, "process")): F.ok(F.process(cwd: "/Users/me/Code/rex")),
            on(F.block(hollow, hollowBlock, "title")): F.ok(F.title("cargo watch")),
            on(F.block(hollow, hollowBlock, "program_status")): F.ok(F.claudeStatus("blocked")),
        ]) { $1 }
    }
}
