import Foundation

/// What Rex looked like at the last summon: its sessions, their tabs, and each tab's focused pane.
/// Rex calls a tab a window and a pane a block.
struct RexSnapshot: Sendable {
    struct Session: Sendable {
        var id: String
        var label: String
        var tabs: [Tab]
        /// The tab Rex shows when the session is selected.
        var activeTabID: String? = nil
        /// Whether a Rex app is attached to the session.
        var isShownInApp = false
        /// The label of the Host the session lives on; nil for a local session.
        var host: String? = nil

        var activeTab: Tab? {
            tabs.first { $0.id == activeTabID } ?? tabs.first
        }
    }

    struct Tab: Sendable {
        var id: String
        var label: String
        var focusedPane: Pane?
        /// Every pane in the tab, in layout order, by block id and label. Only the focused pane's
        /// details are loaded with the snapshot.
        var panes: [(id: String, label: String)] = []
    }

    struct Pane: Sendable {
        var id: String
        var title: String?
        /// The foreground process's working directory (never `pwd`, which is empty without OSC 7).
        var cwd: String?
        var home: String?
        var programStatus: ProgramStatus?
    }

    struct ProgramStatus: Sendable {
        var state: String
        var app: String?
    }

    var sessions: [Session]

    /// The session the user is presumably looking at: the first local one a Rex app is attached to,
    /// else the first local one.
    var currentSession: Session? {
        localSessions.first(where: \.isShownInApp) ?? localSessions.first
    }

    var localSessions: [Session] {
        sessions.filter { $0.host == nil }
    }

    /// This snapshot's sessions followed by those of `others`, in order.
    func joining(_ others: [RexSnapshot]) -> RexSnapshot {
        RexSnapshot(sessions: sessions + others.flatMap(\.sessions))
    }

    /// The labels of the Hosts `rex hosts` lists, in its order.
    static func hostLabels(using runner: any RexRunner) async throws(RexNotFound) -> [String] {
        let output = try await runner.run(["hosts", "--json"])
        return (decode(HostsJSON.self, output)?.hosts ?? []).compactMap(\.host.label).filter { !$0.isEmpty }
    }

    /// The snapshot of `host`, through `rex -S <host>`, or nil if it doesn't answer within `timeout`.
    static func load(onHost host: String, using runner: any RexRunner, within timeout: Duration) async -> RexSnapshot? {
        await withDeadline(timeout) {
            guard var snapshot = try? await load(using: OnHost(runner: runner, host: host)) else { return nil }
            for index in snapshot.sessions.indices { snapshot.sessions[index].host = host }
            return snapshot
        }
    }

    /// Runs the snapshot calls: `ls`, then `session inspect` per session, then `process`, `title` and
    /// `program_status` per tab's focused pane, each stage in parallel.
    static func load(using runner: any RexRunner) async throws(RexNotFound) -> RexSnapshot {
        let ls = try await runner.run(["ls", "--json"])
        let listed = (decode(LsJSON.self, ls)?.sessions ?? [])
        do {
            let sessions = try await withThrowingTaskGroup(of: (Int, Session?).self) { group in
                for (index, entry) in listed.enumerated() {
                    group.addTask { (index, try await loadSession(entry, using: runner)) }
                }
                var loaded: [(Int, Session?)] = []
                for try await result in group { loaded.append(result) }
                return loaded.sorted { $0.0 < $1.0 }.compactMap(\.1)
            }
            return RexSnapshot(sessions: sessions)
        } catch {
            throw RexNotFound()
        }
    }

    private static func loadSession(_ entry: LsJSON.Entry, using runner: any RexRunner) async throws -> Session? {
        let output = try await runner.run(["session", "inspect", entry.session_id, "--json"])
        guard let inspected = decode(InspectJSON.self, output) else {
            return Session(id: entry.session_id, label: entry.label ?? "", tabs: [])
        }
        let tabs = try await withThrowingTaskGroup(of: (Int, Tab).self) { group in
            for (index, window) in inspected.windows.enumerated() {
                group.addTask {
                    let pane = try await window.focused_block_id.asyncMap {
                        try await loadPane($0, session: entry.session_id, using: runner)
                    }
                    let panes = (window.layers ?? []).flatMap { $0.blocks ?? [] }.map { ($0.block_id, $0.label ?? "") }
                    return (index, Tab(id: window.window_id, label: window.label ?? "", focusedPane: pane, panes: panes))
                }
            }
            var loaded: [(Int, Tab)] = []
            for try await tab in group { loaded.append(tab) }
            return loaded.sorted { $0.0 < $1.0 }.map(\.1)
        }
        return Session(
            id: entry.session_id,
            label: inspected.label ?? entry.label ?? "",
            tabs: tabs,
            activeTabID: inspected.active_window_id,
            isShownInApp: (inspected.clients ?? []).contains { $0.info?.kind == "app" }
        )
    }

    /// Loads the title and working directory of every pane in `tab` (not their program status), in parallel.
    static func loadPanes(of tab: Tab, session: String, using runner: any RexRunner) async throws(RexNotFound) -> [Pane] {
        do {
            return try await withThrowingTaskGroup(of: (Int, Pane).self) { group in
                for (index, pane) in tab.panes.enumerated() {
                    group.addTask { (index, try await loadPane(pane.id, session: session, withStatus: false, using: runner)) }
                }
                var loaded: [(Int, Pane)] = []
                for try await pane in group { loaded.append(pane) }
                return loaded.sorted { $0.0 < $1.0 }.map(\.1)
            }
        } catch {
            throw RexNotFound()
        }
    }

    private static func loadPane(
        _ block: String, session: String, withStatus: Bool = true, using runner: any RexRunner
    ) async throws -> Pane {
        func call(_ method: String) async throws -> RexOutput {
            try await runner.run(["block", "call", "-s", session, "-b", block, method])
        }
        async let process = call("process")
        async let title = call("title")
        async let status = withStatus ? call("program_status") : nil
        let processJSON = decode(ProcessJSON.self, try await process)
        let titleJSON = decode(TitleJSON.self, try await title)
        let records = try await status.flatMap { decode(ProgramStatusJSON.self, $0) }?.records ?? []
        // The pane's own record has no id; the others are reported by its program's subagents.
        let own = records.first { $0.id == nil } ?? records.first
        return Pane(
            id: block,
            title: titleJSON?.title.flatMap { $0.isEmpty ? nil : $0 },
            cwd: processJSON?.foreground?.cwd,
            home: processJSON?.home,
            programStatus: own.map { ProgramStatus(state: $0.state, app: $0.app) }
        )
    }

    private static func decode<T: Decodable>(_ type: T.Type, _ output: RexOutput) -> T? {
        guard output.exitCode == 0 else { return nil }
        return try? JSONDecoder().decode(type, from: Data(output.stdout.utf8))
    }
}

// The JSON `rex` prints, as far as Kuzamil reads it.

private struct HostsJSON: Decodable {
    struct Entry: Decodable {
        struct Host: Decodable {
            var label: String?
        }

        var host: Host
    }

    var hosts: [Entry]
}

private struct LsJSON: Decodable {
    struct Entry: Decodable, Sendable {
        var session_id: String
        var label: String?
    }

    var sessions: [Entry]
}

private struct InspectJSON: Decodable {
    struct Window: Decodable, Sendable {
        var window_id: String
        var label: String?
        var focused_block_id: String?
        var layers: [Layer]?
    }

    struct Layer: Decodable, Sendable {
        struct Block: Decodable, Sendable {
            var block_id: String
            var label: String?
        }

        var blocks: [Block]?
    }

    struct Client: Decodable {
        struct Info: Decodable {
            var kind: String?
        }

        var info: Info?
    }

    var label: String?
    var active_window_id: String?
    var windows: [Window]
    var clients: [Client]?
}

private struct ProcessJSON: Decodable {
    struct Foreground: Decodable {
        var cwd: String?
    }

    var foreground: Foreground?
    var home: String?
}

private struct TitleJSON: Decodable {
    var title: String?
}

private struct ProgramStatusJSON: Decodable {
    struct Record: Decodable {
        var id: String?
        var state: String
        var app: String?
    }

    var records: [Record]
}

/// `work`'s value, or nil if it takes longer than `timeout`. Doesn't wait for `work` to notice its
/// cancellation: a `rex` call that hangs can't hold the caller up.
private func withDeadline<T: Sendable>(
    _ timeout: Duration, _ work: @escaping @Sendable () async -> T?
) async -> T? {
    let once = ResumeOnce<T?>()
    return await withCheckedContinuation { continuation in
        let worker = Task {
            let value = await work()
            once.resume(continuation, returning: value)
        }
        Task {
            try? await Task.sleep(for: timeout)
            worker.cancel()
            once.resume(continuation, returning: nil)
        }
    }
}

/// Resumes a continuation the first time only.
private final class ResumeOnce<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var resumed = false

    func resume(_ continuation: CheckedContinuation<T, Never>, returning value: T) {
        let first = lock.withLock {
            defer { resumed = true }
            return !resumed
        }
        if first { continuation.resume(returning: value) }
    }
}

private extension Optional {
    func asyncMap<U>(_ transform: (Wrapped) async throws -> U) async rethrows -> U? {
        guard let self else { return nil }
        return try await transform(self)
    }
}
