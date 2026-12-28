import Foundation

/// The Plugin that lists the Browser Tabs open in running browsers, at the Root and in its Browser Tabs
/// Scope, and brings one to the front or copies its URL.
/// Browsers are read once per summon, each in parallel and under a deadline, so a slow one never holds
/// up the Launcher or the other browsers.
public final class BrowsersPlugin: Plugin {
    public let id = "browsers"
    public let displayName = "Browsers"
    public let description = "Jump to open Safari and Chrome tabs. Chrome's incognito tabs never show; Safari can't say which windows are private, so their tabs show too. Lists only the Tab Group each Safari window shows"
    public let answersAtRoot = true

    static let goToBrowserTab = Action(id: "go-to-browser-tab", label: "Go to Browser Tab")
    /// ⌘↩ on a Browser Tab. There is deliberately no Action that closes a tab.
    static let copyURL = Action(id: "copy-url", label: "Copy URL")

    public let commands = [browserTabs]
    let adapter: any BrowserAdapter
    let state: State

    /// - Parameter readTimeout: how long a browser has to answer before its tabs are left out of this summon.
    public init(adapter: any BrowserAdapter, readTimeout: Duration = .milliseconds(300)) {
        self.adapter = adapter
        state = State(adapter: adapter, readTimeout: readTimeout)
    }

    public func summoned() async {
        await state.refreshIfStale()
    }

    public func dismissed() async {
        await state.markStale()
    }

    /// At the Root and in the Browser Tabs Scope, each browser's Browser Tabs join the batch as that
    /// browser answers. The Launcher matches them against the query the same way in both.
    public func results(for query: Query) -> AsyncStream<ResultBatch> {
        guard query.scope == nil || query.scope?.commandID == Self.browserTabs.id else { return AsyncStream { $0.finish() } }
        return AsyncStream { continuation in
            let task = Task { [state] in
                for await reads in await state.reads() {
                    continuation.yield(ResultBatch(reads.flatMap(Self.results), leading: reads.compactMap(Self.allowResult)))
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// ↩ on a Browser Tab: brings the tab to the front, or opens its URL in a new tab if it has closed
    /// since the summon's read, and dismisses. Fails if the browser couldn't be asked.
    /// ⌘↩: copies the tab's full URL (fragment included) and dismisses.
    /// ↩ on an Allow Result: see `performAllowing`.
    public func perform(_ result: Result, action: Action) async -> Outcome {
        if let outcome = await performAllowing(result, action: action) { return outcome }
        guard let (browser, tab) = await state.tab(result.id) else { return .stayOpen }
        switch action.id {
        case Self.copyURL.id:
            await adapter.copyToClipboard(tab.url)
            return .dismiss
        case Self.goToBrowserTab.id:
            return await goTo(tab, in: browser)
        default:
            return .stayOpen
        }
    }

    private func goTo(_ tab: OpenBrowserTab, in browser: Browser) async -> Outcome {
        do {
            if try await !adapter.focus(tab.address, in: browser) {
                await adapter.open(tab.url, in: browser)
            }
            return .dismiss
        } catch {
            return .failed
        }
    }

    private static func results(of read: BrowserRead) -> [Result] {
        read.tabs.map { tab in
            Result(
                id: tab.id,
                title: tab.title.isEmpty ? tab.url : tab.title,
                subtitle: "\(read.running.browser.displayName) · \(withoutScheme(tab.url))",
                icon: .fileIcon(path: read.running.appPath),
                extraMatchFields: [tab.url, read.running.browser.displayName],
                actions: .available(primary: goToBrowserTab, secondary: [.command: copyURL])
            )
        }
    }

    private static func withoutScheme(_ url: String) -> String {
        url.range(of: "://").map { String(url[$0.upperBound...]) } ?? url
    }

    /// One browser's Browser Tabs, as read this summon. A browser Kuzamil isn't allowed to control isn't
    /// read, so has none.
    struct BrowserRead: Sendable {
        var running: RunningBrowser
        var permission: BrowserPermission
        var tabs: [OpenBrowserTab]
    }

    /// This summon's reads: one per running supported browser, in `Browser.supported` order.
    actor State {
        private let adapter: any BrowserAdapter
        private let readTimeout: Duration
        /// Nil inside means the browser missed the deadline or couldn't be read.
        private var loading: Task<[Task<BrowserRead?, Never>], Never>?
        /// Whether the reads belong to the current summon. A query can arrive before the summoned hook,
        /// so whichever comes first starts them.
        private var isFresh = false

        init(adapter: any BrowserAdapter, readTimeout: Duration) {
            self.adapter = adapter
            self.readTimeout = readTimeout
        }

        func refreshIfStale() {
            guard !isFresh else { return }
            isFresh = true
            let adapter = adapter, readTimeout = readTimeout
            loading = Task {
                await adapter.runningBrowsers(among: Browser.supported).map { running in
                    Task {
                        await withDeadline(readTimeout) {
                            guard let permission = await adapter.permission(for: running.browser) else { return nil }
                            guard permission == .allowed else { return BrowserRead(running: running, permission: permission, tabs: []) }
                            guard let windows = try? await adapter.windows(of: running.browser) else { return nil }
                            let tabs = OpenBrowserTab.list(in: windows, of: running.browser)
                            return BrowserRead(running: running, permission: .allowed, tabs: tabs)
                        }
                    }
                }
            }
        }

        func markStale() {
            isFresh = false
        }

        /// The reads that have answered so far, again each time another answers.
        func reads() async -> AsyncStream<[BrowserRead]> {
            refreshIfStale()
            let reads = await loading?.value ?? []
            return AsyncStream { continuation in
                let task = Task {
                    var answered = [BrowserRead?](repeating: nil, count: reads.count)
                    await withTaskGroup(of: (Int, BrowserRead?).self) { group in
                        for (index, read) in reads.enumerated() {
                            group.addTask { (index, await read.value) }
                        }
                        for await (index, read) in group where read != nil {
                            answered[index] = read
                            continuation.yield(answered.compactMap { $0 })
                        }
                    }
                    continuation.finish()
                }
                continuation.onTermination = { _ in task.cancel() }
            }
        }

        /// The Browser Tab with `id` from this summon's reads, and the browser it's in.
        func tab(_ id: String) async -> (browser: Browser, tab: OpenBrowserTab)? {
            for reading in await loading?.value ?? [] {
                if let read = await reading.value, let tab = read.tabs.first(where: { $0.id == id }) {
                    return (read.running.browser, tab)
                }
            }
            return nil
        }
    }
}
