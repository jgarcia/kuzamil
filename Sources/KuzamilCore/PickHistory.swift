import Foundation

/// What the Launcher has learned from the user's picks: the Result last picked for each query, and
/// how often and recently each Result was picked. Keyed by (Plugin id, Result id).
@MainActor
public final class PickHistory {
    /// A picked Result: the Plugin that contributed it and its id. A Command is kept apart from a
    /// Result of the same Plugin that happens to share its id.
    struct Key: Hashable, Codable {
        var pluginID: String
        var resultID: String
        var isCommand: Bool

        init(_ id: LauncherResult.ID) {
            pluginID = id.pluginID
            resultID = id.resultID
            isCommand = id.isCommand
        }
    }

    /// The last pick per folded query string.
    private var lastPicks: [String: Key] = [:]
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
        if !query.isEmpty { lastPicks[query] = Key(id) }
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
