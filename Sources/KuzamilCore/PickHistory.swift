import Foundation

/// What the Launcher has learned from the user's picks: the Result last picked for each query, and
/// how often and recently each Result was picked. Keyed by (Plugin id, Result id).
@MainActor
public final class PickHistory {
    /// A picked Result: the Plugin that contributed it and its id. A Command is kept apart from a
    /// Result of the same Plugin that happens to share its id.
    nonisolated struct Key: Hashable, Codable {
        var pluginID: String
        var resultID: String
        var isCommand: Bool

        init(_ id: LauncherResult.ID) {
            pluginID = id.pluginID
            resultID = id.resultID
            isCommand = id.isCommand
        }
    }

    /// A decayed count of picks: `count` as of `updated`, halving every `halfLife` since.
    nonisolated struct Frecency: Codable {
        var count: Double
        var updated: Date

        func value(at now: Date) -> Double {
            count * pow(0.5, now.timeIntervalSince(updated) / PickHistory.halfLife)
        }
    }

    /// How long a pick takes to count half as much.
    nonisolated static let halfLife: TimeInterval = 14 * 24 * 60 * 60

    /// The last pick per folded query string.
    private var lastPicks: [String: Key] = [:]
    private var frecencies: [Key: Frecency] = [:]
    private let clock: () -> Date

    /// - Parameters:
    ///   - file: where the history is kept, or nil to keep it only in memory.
    ///   - clock: the current time.
    public init(file: URL? = nil, clock: @escaping () -> Date = Date.init) {
        self.clock = clock
    }

    /// Records that the user picked `id` for `query`.
    func record(_ id: LauncherResult.ID, for query: String) {
        let query = query.folded
        let key = Key(id)
        if !query.isEmpty { lastPicks[query] = key }
        let now = clock()
        frecencies[key] = Frecency(count: (frecencies[key]?.value(at: now) ?? 0) + 1, updated: now)
    }

    /// How often and recently `id` was picked: one per pick, halving every `halfLife`.
    func frecency(of id: LauncherResult.ID) -> Double {
        frecencies[Key(id)]?.value(at: clock()) ?? 0
    }

    /// The Result last picked for `query`, or else for the longest stored query that `query` extends.
    func lastPick(for query: String) -> LauncherResult.ID? {
        let query = query.folded
        guard let stored = lastPicks.keys.filter({ query.hasPrefix($0) }).max(by: { $0.count < $1.count }),
              let key = lastPicks[stored]
        else { return nil }
        return LauncherResult.ID(pluginID: key.pluginID, resultID: key.resultID, isCommand: key.isCommand)
    }
}
