import AppKit
import KuzamilCore

/// Spotlight queries through NSMetadataQuery. Spotlight's Privacy exclusions apply by themselves,
/// since excluded folders aren't indexed.
final class SystemSpotlightQuery: SpotlightQuery {
    /// The most items read from one query, so a short query in a big home folder stays quick.
    static let maxItems = 2000
    /// The most recently used items read; the Launcher shows at most 30, and some get excluded.
    static let maxRecentItems = 100
    /// How far back "recently used" reaches.
    static let recentDays = 30

    func items(namesContaining text: String, in folder: String) async -> [SpotlightItem] {
        // LIKE treats * and ? as wildcards and \ as an escape, so escape them in the user's text.
        let escaped = text.replacing("\\", with: "\\\\").replacing("*", with: "\\*").replacing("?", with: "\\?")
        let predicate = { @Sendable in NSPredicate(format: "%K LIKE[cd] %@", NSMetadataItemFSNameKey, "*\(escaped)*") }
        return await run(predicate, in: folder, sortedByLastUsed: false, limit: Self.maxItems)
    }

    func recentlyUsedItems(in folder: String) async -> [SpotlightItem] {
        let since = Date().addingTimeInterval(-Double(Self.recentDays) * 86_400)
        let predicate = { @Sendable in NSPredicate(format: "%K >= %@", NSMetadataItemLastUsedDateKey, since as NSDate) }
        return await run(predicate, in: folder, sortedByLastUsed: true, limit: Self.maxRecentItems)
    }

    private func run(_ predicate: @escaping @Sendable () -> NSPredicate, in folder: String, sortedByLastUsed: Bool, limit: Int) async -> [SpotlightItem] {
        let search = await MetadataSearch()
        return await withTaskCancellationHandler {
            await search.run(predicate, in: folder, sortedByLastUsed: sortedByLastUsed, limit: limit)
        } onCancel: {
            Task { @MainActor in search.cancel() }
        }
    }

    /// Asks `mdutil` about the folder's volume, at most once every half minute (it's a process launch).
    func status(of folder: String) async -> SpotlightStatus {
        await statusCache.status(of: folder)
    }

    private let statusCache = StatusCache()
}

/// Remembers the last `mdutil -s` answer for a little while.
private actor StatusCache {
    private var cached: (folder: String, status: SpotlightStatus, at: Date)?

    func status(of folder: String) async -> SpotlightStatus {
        if let cached, cached.folder == folder, Date().timeIntervalSince(cached.at) < 30 { return cached.status }
        let status = await Task.detached { Self.readStatus(of: folder) }.value
        cached = (folder, status, Date())
        return status
    }

    /// `mdutil -s` on a plain folder answers "unknown indexing state", so ask about its volume.
    /// It says "Indexing enabled." or "Indexing disabled." (or that the Spotlight server is
    /// disabled); anything else is taken to mean the index is still being built.
    private static func readStatus(of folder: String) -> SpotlightStatus {
        let url = URL(filePath: folder)
        let volume = (try? url.resourceValues(forKeys: [.volumeURLKey]).volume)?.path(percentEncoded: false) ?? "/"
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/mdutil")
        process.arguments = ["-s", volume]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        do { try process.run() } catch { return .ready } // can't tell: don't claim a problem
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let output = String(decoding: data, as: UTF8.self).lowercased()
        if output.contains("disabled") { return .off }
        if output.contains("indexing enabled") { return .ready }
        return .indexing
    }
}

/// One NSMetadataQuery, run on the main thread (it needs a run loop) until it finishes gathering
/// or is cancelled.
@MainActor
private final class MetadataSearch {
    private let query = NSMetadataQuery()
    private var observer: NSObjectProtocol?
    private var continuation: CheckedContinuation<[SpotlightItem], Never>?
    private var isCancelled = false
    private var limit = 0

    func run(_ predicate: @Sendable () -> NSPredicate, in folder: String, sortedByLastUsed: Bool, limit: Int) async -> [SpotlightItem] {
        guard !isCancelled else { return [] }
        self.limit = limit
        return await withCheckedContinuation { continuation in
            self.continuation = continuation
            query.predicate = predicate()
            query.searchScopes = [URL(filePath: folder)]
            if sortedByLastUsed {
                query.sortDescriptors = [NSSortDescriptor(key: NSMetadataItemLastUsedDateKey, ascending: false)]
            }
            observer = NotificationCenter.default.addObserver(
                forName: .NSMetadataQueryDidFinishGathering, object: query, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.finish() }
            }
            if !query.start() { finish() }
        }
    }

    func cancel() {
        isCancelled = true
        complete(with: [])
    }

    private func finish() {
        query.disableUpdates()
        var items: [SpotlightItem] = []
        for index in 0..<min(query.resultCount, limit) {
            guard let item = query.result(at: index) as? NSMetadataItem,
                  let path = item.value(forAttribute: NSMetadataItemPathKey) as? String
            else { continue }
            let name = item.value(forAttribute: NSMetadataItemFSNameKey) as? String ?? (path as NSString).lastPathComponent
            let lastUsed = item.value(forAttribute: NSMetadataItemLastUsedDateKey) as? Date
            // A package (an app, a .pages document) has its own content type, so it counts as a file.
            let isFolder = item.value(forAttribute: NSMetadataItemContentTypeKey) as? String == "public.folder"
            items.append(SpotlightItem(path: path, name: name, lastUsed: lastUsed, isFolder: isFolder))
        }
        complete(with: items)
    }

    private func complete(with items: [SpotlightItem]) {
        query.stop()
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        continuation?.resume(returning: items)
        continuation = nil
    }
}

/// Does things with files through NSWorkspace and the general pasteboard.
final class SystemFileWorkspace: FileWorkspace {
    func open(path: String) async {
        _ = await MainActor.run { NSWorkspace.shared.open(URL(filePath: path)) }
    }

    func revealInFinder(path: String) async {
        await MainActor.run { NSWorkspace.shared.activateFileViewerSelecting([URL(filePath: path)]) }
    }

    func copyToClipboard(_ text: String) async {
        await MainActor.run {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        }
    }
}
