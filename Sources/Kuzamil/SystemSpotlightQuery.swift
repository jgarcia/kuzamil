import AppKit
import KuzamilCore

/// Spotlight name queries through NSMetadataQuery. Spotlight's Privacy exclusions apply by
/// themselves, since excluded folders aren't indexed.
final class SystemSpotlightQuery: SpotlightQuery {
    /// The most items read from one query, so a short query in a big home folder stays quick.
    static let maxItems = 2000

    func items(namesContaining text: String, in folder: String) async -> [SpotlightItem] {
        let search = await MetadataSearch()
        return await withTaskCancellationHandler {
            await search.run(namesContaining: text, in: folder)
        } onCancel: {
            Task { @MainActor in search.cancel() }
        }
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

    func run(namesContaining text: String, in folder: String) async -> [SpotlightItem] {
        guard !isCancelled else { return [] }
        return await withCheckedContinuation { continuation in
            self.continuation = continuation
            // LIKE treats * and ? as wildcards and \ as an escape, so escape them in the user's text.
            let escaped = text.replacing("\\", with: "\\\\").replacing("*", with: "\\*").replacing("?", with: "\\?")
            query.predicate = NSPredicate(format: "%K LIKE[cd] %@", NSMetadataItemFSNameKey, "*\(escaped)*")
            query.searchScopes = [URL(filePath: folder)]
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
        for index in 0..<min(query.resultCount, SystemSpotlightQuery.maxItems) {
            guard let item = query.result(at: index) as? NSMetadataItem,
                  let path = item.value(forAttribute: NSMetadataItemPathKey) as? String
            else { continue }
            let name = item.value(forAttribute: NSMetadataItemFSNameKey) as? String ?? (path as NSString).lastPathComponent
            items.append(SpotlightItem(path: path, name: name))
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

/// Opens files with NSWorkspace.
final class SystemFileWorkspace: FileWorkspace {
    func open(path: String) async {
        _ = await MainActor.run { NSWorkspace.shared.open(URL(filePath: path)) }
    }
}
