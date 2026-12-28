import Foundation
import KuzamilCore
import Testing

/// A scripted set of browsers: which are running, what each holds, and every call made.
final class FakeBrowserAdapter: BrowserAdapter, @unchecked Sendable {
    static let safariApp = "/Applications/Safari.app"
    static let chromeApp = "/Applications/Google Chrome.app"

    private let lock = NSLock()
    private var running: [RunningBrowser]
    private var windows: [String: [BrowserWindow]]
    private var hanging: Set<String> = []
    private var readDelay: Duration = .zero
    private var held: Set<String> = []
    private var gone: Set<BrowserTabAddress> = []
    private var focusFails = false
    private var permissions: [String: BrowserPermission] = [:]
    private var unknownPermission: Set<String> = []
    private var _calls: [String] = []

    init(running: [RunningBrowser] = [RunningBrowser(browser: .safari, appPath: safariApp)], safari: [BrowserWindow] = []) {
        self.running = running
        windows = [Browser.safari.bundleID: safari]
    }

    /// Safari and Chrome both running.
    init(safari: [BrowserWindow], chrome: [BrowserWindow]) {
        running = [RunningBrowser(browser: .safari, appPath: Self.safariApp), RunningBrowser(browser: .chrome, appPath: Self.chromeApp)]
        windows = [Browser.safari.bundleID: safari, Browser.chrome.bundleID: chrome]
    }

    /// "running", "permission <bundle id>", "read <bundle id>", "focus <bundle id> <window>/<tab>",
    /// "open <bundle id> <url>", "copy <text>", "request <bundle id>", "automation settings", in order.
    var calls: [String] { lock.withLock { _calls } }

    /// Reads of `browser` don't answer until cancelled, like a hung browser.
    func hang(_ browser: Browser) { lock.withLock { _ = hanging.insert(browser.bundleID) } }

    /// Reads take `delay` to answer, like a slow browser.
    func answerReads(after delay: Duration) { lock.withLock { readDelay = delay } }

    /// Reads of `browser` don't answer until `release(_:)`, like a slow browser, but with no race against a clock.
    func hold(_ browser: Browser) { lock.withLock { _ = held.insert(browser.bundleID) } }
    func release(_ browser: Browser) { lock.withLock { _ = held.remove(browser.bundleID) } }

    /// Whether Kuzamil may control `browser` (allowed unless set).
    func setPermission(_ browser: Browser, _ permission: BrowserPermission) { lock.withLock { permissions[browser.bundleID] = permission } }

    /// macOS can't say whether Kuzamil may control `browser`, as when it quits during the check.
    func quitDuringPermissionCheck(_ browser: Browser) { lock.withLock { _ = unknownPermission.insert(browser.bundleID) } }

    /// Focusing fails, as when Safari refuses or doesn't answer.
    func failFocus() { lock.withLock { focusFails = true } }

    /// The tab at `address` has closed since the browser was read.
    func close(_ address: BrowserTabAddress) { lock.withLock { _ = gone.insert(address) } }

    private func record(_ call: String) { lock.withLock { _calls.append(call) } }

    func runningBrowsers(among browsers: [Browser]) async -> [RunningBrowser] {
        record("running")
        return lock.withLock { running.filter { browsers.contains($0.browser) } }
    }

    func permission(for browser: Browser) async -> BrowserPermission? {
        record("permission \(browser.bundleID)")
        return lock.withLock { unknownPermission.contains(browser.bundleID) ? nil : permissions[browser.bundleID] ?? .allowed }
    }

    func requestPermission(for browser: Browser) async {
        record("request \(browser.bundleID)")
    }

    func openAutomationSettings() async {
        record("automation settings")
    }

    func windows(of browser: Browser) async throws -> [BrowserWindow] {
        record("read \(browser.bundleID)")
        if lock.withLock({ hanging.contains(browser.bundleID) }) {
            try? await Task.sleep(for: .seconds(60))
        }
        try? await Task.sleep(for: lock.withLock { readDelay })
        while lock.withLock({ held.contains(browser.bundleID) }), !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(5))
        }
        return lock.withLock { windows[browser.bundleID] ?? [] }
    }

    func focus(_ tab: BrowserTabAddress, in browser: Browser) async throws -> Bool {
        record("focus \(browser.bundleID) \(tab.windowID)/\(tab.tabIndex)")
        if lock.withLock({ focusFails }) { throw FocusFailed() }
        return lock.withLock { !gone.contains(tab) }
    }

    func open(_ url: String, in browser: Browser) async {
        record("open \(browser.bundleID) \(url)")
    }

    func copyToClipboard(_ text: String) async {
        record("copy \(text)")
    }
}

struct FocusFailed: Error {}

fileprivate extension Launcher {
    /// The Results shown that aren't Commands (here, the Browser Tabs).
    var nonCommandResults: [LauncherResult] { results.filter { $0.command == nil } }
}

func browserWindow(
    _ id: String, private isPrivate: Bool = false, current: Int? = 0, _ tabs: [(title: String, url: String)]
) -> BrowserWindow {
    BrowserWindow(id: id, isPrivate: isPrivate, tabs: tabs.map { BrowserWindow.Tab(title: $0.title, url: $0.url) }, currentTab: current)
}

struct BrowsersPluginTests {
    static let issues = (title: "Issues · jgarcia/kuzamil", url: "https://github.com/jgarcia/kuzamil/issues")
    static let docs = (title: "Agents · Rex Docs", url: "https://www.superlogical.com/rex/docs/automate/agent-skill")

    func rootResults(_ plugin: BrowsersPlugin, _ text: String = "a") async -> [Result] {
        await lastBatch(plugin, Query(text: text)).results
    }

    func lastBatch(_ plugin: BrowsersPlugin, _ query: Query) async -> ResultBatch {
        var last = ResultBatch([])
        for await batch in plugin.results(for: query) { last = batch }
        return last
    }

    @Test func eachOpenSafariTabIsABrowserTabAtTheRootTitledByItsPageAndSubtitledBySafariAndItsURL() async throws {
        let plugin = BrowsersPlugin(adapter: FakeBrowserAdapter(safari: [browserWindow("w1", [Self.issues, Self.docs])]))

        await plugin.summoned()
        let results = await rootResults(plugin)

        #expect(plugin.answersAtRoot)
        #expect(results.map(\.title) == ["Issues · jgarcia/kuzamil", "Agents · Rex Docs"])
        let tab = try #require(results.first)
        #expect(tab.id == "com.apple.Safari https://github.com/jgarcia/kuzamil/issues")
        #expect(tab.subtitle == "Safari · github.com/jgarcia/kuzamil/issues")
        #expect(tab.icon == .fileIcon(path: "/Applications/Safari.app"))
        #expect(tab.extraMatchFields == ["https://github.com/jgarcia/kuzamil/issues", "Safari"])
        #expect(tab.action(for: nil)?.label == "Go to Browser Tab")
    }

    @Test func eachOpenChromeTabIsABrowserTabSubtitledByChromeAndItsURLWithChromesIcon() async throws {
        let plugin = BrowsersPlugin(adapter: FakeBrowserAdapter(safari: [], chrome: [browserWindow("1", [Self.issues])]))

        let tab = try #require(await rootResults(plugin).first)

        #expect(tab.title == Self.issues.title)
        #expect(tab.id == "com.google.Chrome https://github.com/jgarcia/kuzamil/issues")
        #expect(tab.subtitle == "Chrome · github.com/jgarcia/kuzamil/issues")
        #expect(tab.icon == .fileIcon(path: "/Applications/Google Chrome.app"))
    }

    @Test func theSamePageOpenInSafariAndInChromeIsTwoBrowserTabs() async {
        let plugin = BrowsersPlugin(adapter: FakeBrowserAdapter(safari: [browserWindow("w1", [Self.issues])], chrome: [browserWindow("1", [Self.issues])]))

        #expect(await rootResults(plugin).map(\.subtitle) == [
            "Safari · github.com/jgarcia/kuzamil/issues", "Chrome · github.com/jgarcia/kuzamil/issues",
        ])
    }

    @Test @MainActor func typingChromeNarrowsToChromesBrowserTabs() async throws {
        let adapter = FakeBrowserAdapter(safari: [browserWindow("w1", [Self.issues])], chrome: [browserWindow("1", [Self.docs])])
        let launcher = Launcher(registry: PluginRegistry([BrowsersPlugin(adapter: adapter)]))

        launcher.summon()
        launcher.setQuery("chrome")

        try await eventually { launcher.nonCommandResults.map(\.result.title) == [Self.docs.title] }
    }

    @Test(arguments: ["superlogical", "safari"])
    @MainActor func aBrowserTabIsFoundByPartOfItsURLOrByItsBrowsersName(text: String) async throws {
        let adapter = FakeBrowserAdapter(safari: [browserWindow("w1", [Self.docs])])
        let launcher = Launcher(registry: PluginRegistry([BrowsersPlugin(adapter: adapter)]))

        launcher.summon()
        launcher.setQuery(text)

        try await eventually { launcher.nonCommandResults.map(\.result.title) == [Self.docs.title] }
    }

    @Test func aBrowserTabWithNoTitleIsTitledByItsURL() async {
        let plugin = BrowsersPlugin(adapter: FakeBrowserAdapter(safari: [browserWindow("w1", [("", "https://example.com/")])]))

        #expect(await rootResults(plugin).map(\.title) == ["https://example.com/"])
    }

    @Test func browserTabsOnTheSamePageAcrossWindowsShowAsOneResultThatGoesToTheFrontmostWindowsCopy() async throws {
        let adapter = FakeBrowserAdapter(safari: [
            browserWindow("front", [(Self.issues.title, Self.issues.url + "#open")]),
            browserWindow("back", [Self.docs, Self.issues, ("Search", Self.issues.url + "?q=bug")]),
        ])
        let plugin = BrowsersPlugin(adapter: adapter)

        let results = await rootResults(plugin)

        #expect(results.map(\.id) == [
            "com.apple.Safari \(Self.issues.url)",
            "com.apple.Safari \(Self.docs.url)",
            "com.apple.Safari \(Self.issues.url)?q=bug",
        ])
        _ = await plugin.perform(results[0], action: try #require(results[0].action(for: nil)))
        #expect(adapter.calls.last == "focus com.apple.Safari front/0")
    }

    @Test func aBlankSafariTabIsNotABrowserTab() async {
        let plugin = BrowsersPlugin(adapter: FakeBrowserAdapter(safari: [browserWindow("w1", [("", ""), Self.issues])]))

        #expect(await rootResults(plugin).map(\.title) == [Self.issues.title])
    }

    @Test func whenSafariIsNotRunningItIsNeverReadAndContributesNoBrowserTabs() async {
        let adapter = FakeBrowserAdapter(running: [], safari: [browserWindow("w1", [Self.issues])])
        let plugin = BrowsersPlugin(adapter: adapter)

        await plugin.summoned()
        let results = await rootResults(plugin)

        #expect(results.isEmpty)
        #expect(adapter.calls == ["running"])
    }

    @Test func aBrowserTabInAPrivateWindowIsNeverAResult() async {
        let plugin = BrowsersPlugin(adapter: FakeBrowserAdapter(safari: [
            browserWindow("private", private: true, [("Secret", "https://example.com/secret")]),
            browserWindow("w2", [Self.issues]),
        ]))

        #expect(await rootResults(plugin).map(\.title) == [Self.issues.title])
    }

    @Test func eachSummonReadsSafariAgain() async {
        let adapter = FakeBrowserAdapter(safari: [browserWindow("w1", [Self.issues])])
        let plugin = BrowsersPlugin(adapter: adapter)

        await plugin.summoned()
        _ = await rootResults(plugin, "a")
        _ = await rootResults(plugin, "ab") // typing filters this summon's read
        await plugin.dismissed()
        await plugin.summoned()
        _ = await rootResults(plugin, "a")

        #expect(adapter.calls == [
            "running", "permission com.apple.Safari", "read com.apple.Safari",
            "running", "permission com.apple.Safari", "read com.apple.Safari",
        ])
    }

    @Test func aSafariThatMissesTheDeadlineContributesNothing() async {
        let adapter = FakeBrowserAdapter(safari: [browserWindow("w1", [Self.issues])])
        adapter.hang(.safari)
        let plugin = BrowsersPlugin(adapter: adapter, readTimeout: .milliseconds(50))

        let started = ContinuousClock.now
        let results = await rootResults(plugin)

        #expect(results.isEmpty)
        #expect(ContinuousClock.now - started < .seconds(1))
    }

    @Test(arguments: [Browser.safari, Browser.chrome])
    func aBrowserThatMissesTheDeadlineDoesntHoldBackTheOthersBrowserTabs(hung: Browser) async {
        let adapter = FakeBrowserAdapter(safari: [browserWindow("w1", [Self.issues])], chrome: [browserWindow("1", [Self.docs])])
        adapter.hang(hung)
        let plugin = BrowsersPlugin(adapter: adapter, readTimeout: .milliseconds(50))

        let started = ContinuousClock.now
        let results = await rootResults(plugin)

        #expect(results.map(\.title) == [hung == .safari ? Self.docs.title : Self.issues.title])
        #expect(ContinuousClock.now - started < .seconds(1))
    }

    @Test @MainActor func aSlowBrowsersBrowserTabsStreamInAfterTheOthers() async throws {
        let adapter = FakeBrowserAdapter(safari: [browserWindow("w1", [Self.issues])], chrome: [browserWindow("1", [Self.docs])])
        adapter.hold(.safari)
        let launcher = Launcher(registry: PluginRegistry([BrowsersPlugin(adapter: adapter, readTimeout: .seconds(10))]))

        launcher.summon()
        launcher.setQuery("o")
        try await eventually { launcher.nonCommandResults.map(\.result.title) == [Self.docs.title] }
        adapter.release(.safari)
        try await eventually { launcher.nonCommandResults.count == 2 }
    }

    @Test func aBrowserTabInAChromeIncognitoWindowIsNeverAResult() async {
        let plugin = BrowsersPlugin(adapter: FakeBrowserAdapter(safari: [], chrome: [
            browserWindow("1", private: true, [("Secret", "https://example.com/secret")]),
            browserWindow("2", [Self.docs]),
        ]))

        #expect(await rootResults(plugin).map(\.title) == [Self.docs.title])
    }

    @Test @MainActor func otherPluginsResultsNeverWaitForSafariAndItsBrowserTabsStreamIn() async throws {
        let adapter = FakeBrowserAdapter(safari: [browserWindow("w1", [Self.issues])])
        adapter.answerReads(after: .milliseconds(200))
        let apps = FakePlugin(id: "apps", results: [result("app", "Issue Tracker")])
        let launcher = Launcher(registry: PluginRegistry([BrowsersPlugin(adapter: adapter, readTimeout: .seconds(2)), apps]))

        launcher.summon()
        launcher.setQuery("issue")
        try await eventually(timeout: 0.15) { launcher.results.map(\.result.id) == ["app"] }
        try await eventually { launcher.results.count == 2 }

        #expect(Set(launcher.results.map(\.result.title)) == ["Issue Tracker", Self.issues.title])
    }

    @Test @MainActor func aTurnedOffBrowsersPluginContributesNoBrowserTabs() async throws {
        let adapter = FakeBrowserAdapter(safari: [browserWindow("w1", [Self.issues])])
        let apps = FakePlugin(id: "apps", results: [result("app", "Issue Tracker")])
        let launcher = Launcher(registry: PluginRegistry([BrowsersPlugin(adapter: adapter), apps], isTurnedOn: { $0 != "browsers" }))

        launcher.summon()
        launcher.setQuery("issue")
        try await eventually { !launcher.results.isEmpty }
        try await settle()

        #expect(launcher.results.map(\.result.id) == ["app"])
        #expect(adapter.calls.isEmpty)
    }

    // MARK: Going to a Browser Tab

    func goTo(_ title: String, _ adapter: FakeBrowserAdapter) async throws -> (Outcome, [String]) {
        let plugin = BrowsersPlugin(adapter: adapter)
        let tab = try #require(await rootResults(plugin).first { $0.title == title })
        let before = adapter.calls.count
        let outcome = await plugin.perform(tab, action: try #require(tab.action(for: nil)))
        return (outcome, Array(adapter.calls.dropFirst(before)))
    }

    @Test func goToBrowserTabFocusesTheTabInItsWindowAndDismisses() async throws {
        let adapter = FakeBrowserAdapter(safari: [browserWindow("w1", [Self.issues]), browserWindow("w2", [Self.docs])])

        let (outcome, calls) = try await goTo(Self.docs.title, adapter)

        #expect(calls == ["focus com.apple.Safari w2/0"])
        #expect(outcome == .dismiss)
    }

    @Test func goToABrowserTabThatHasClosedOpensItsURLInANewSafariTabAndDismisses() async throws {
        let adapter = FakeBrowserAdapter(safari: [browserWindow("w1", [Self.issues, Self.docs])])
        adapter.close(BrowserTabAddress(windowID: "w1", tabIndex: 1, url: Self.docs.url))

        let (outcome, calls) = try await goTo(Self.docs.title, adapter)

        #expect(calls == ["focus com.apple.Safari w1/1", "open com.apple.Safari \(Self.docs.url)"])
        #expect(outcome == .dismiss)
    }

    @Test func goToAChromeBrowserTabFocusesItInChromeOrElseOpensItsURLThere() async throws {
        let adapter = FakeBrowserAdapter(safari: [browserWindow("w1", [Self.issues])], chrome: [browserWindow("7", [Self.issues, Self.docs])])
        adapter.close(BrowserTabAddress(windowID: "7", tabIndex: 1, url: Self.docs.url))

        let (outcome, calls) = try await goTo(Self.docs.title, adapter)

        #expect(calls == ["focus com.google.Chrome 7/1", "open com.google.Chrome \(Self.docs.url)"])
        #expect(outcome == .dismiss)
    }

    @Test func whenFocusingFailsGoToBrowserTabFailsWithoutOpeningAnotherTab() async throws {
        let adapter = FakeBrowserAdapter(safari: [browserWindow("w1", [Self.issues])])
        adapter.failFocus()

        let (outcome, calls) = try await goTo(Self.issues.title, adapter)

        #expect(calls == ["focus com.apple.Safari w1/0"])
        #expect(outcome == .failed)
    }

    // MARK: Copying a Browser Tab's URL

    @Test func commandReturnOnABrowserTabCopiesItsFullURLAndDismissesWithoutVisitingIt() async throws {
        let anchored = (title: Self.issues.title, url: Self.issues.url + "?q=bug#comment-3")
        let adapter = FakeBrowserAdapter(safari: [browserWindow("w1", [anchored])])
        let plugin = BrowsersPlugin(adapter: adapter)
        let tab = try #require(await rootResults(plugin).first)
        let copy = try #require(tab.action(for: .command))

        let before = adapter.calls.count
        let outcome = await plugin.perform(tab, action: copy)

        #expect(copy.label == "Copy URL")
        #expect(Array(adapter.calls.dropFirst(before)) == ["copy \(anchored.url)"])
        #expect(outcome == .dismiss)
    }

    @Test func noActionOnABrowserTabClosesIt() async throws {
        let plugin = BrowsersPlugin(adapter: FakeBrowserAdapter(safari: [browserWindow("w1", [Self.issues])]))
        let tab = try #require(await rootResults(plugin).first)

        guard case let .available(primary, secondary) = tab.actions else { Issue.record("no Actions"); return }
        #expect([primary.label] + Modifier.allCases.compactMap { secondary[$0]?.label } == ["Go to Browser Tab", "Copy URL"])
    }

    // MARK: The Browser Tabs Scope

    @Test(arguments: ["browser", "tabs", "safari", "chrome"])
    @MainActor func theBrowserTabsCommandAnswersAtTheRootToTabsSafariAndChromeAndEntersItsScope(text: String) async throws {
        let launcher = Launcher(registry: PluginRegistry([BrowsersPlugin(adapter: FakeBrowserAdapter(safari: []))]))

        launcher.summon()
        launcher.setQuery(text)
        try await eventually { launcher.results.contains { $0.command?.name == "Browser Tabs" } }
        for _ in launcher.results where launcher.selectedResult?.command?.name != "Browser Tabs" { launcher.handle(.down) }
        launcher.handle(.enter())

        try await eventually { launcher.breadcrumb == ["Browser Tabs"] }
        #expect(launcher.placeholder == "Search tabs…")
    }

    static let browserTabsScope = ScopeTarget(pluginID: "browsers", commandID: "browser-tabs")

    @Test func theBrowserTabsScopeListsEveryBrowserTabWithTheSameActionsAsAtTheRoot() async throws {
        let adapter = FakeBrowserAdapter(safari: [browserWindow("w1", [Self.issues])], chrome: [browserWindow("1", [Self.docs])])
        let plugin = BrowsersPlugin(adapter: adapter)
        let atRoot = await rootResults(plugin)

        var inScope: [Result] = []
        for await batch in plugin.results(for: Query(text: "", scope: Self.browserTabsScope)) { inScope = batch.results }

        #expect(inScope.map(\.title) == [Self.issues.title, Self.docs.title])
        #expect(inScope == atRoot)
        let chromeTab = try #require(inScope.last)
        _ = await plugin.perform(chromeTab, action: try #require(chromeTab.action(for: nil)))
        #expect(adapter.calls.last == "focus com.google.Chrome 1/0")
    }

    @Test @MainActor func insideTheBrowserTabsScopeTypingMatchesBrowserTabsAsAtTheRoot() async throws {
        let adapter = FakeBrowserAdapter(safari: [browserWindow("w1", [Self.issues])], chrome: [browserWindow("1", [Self.docs])])
        let apps = FakePlugin(id: "apps", results: [result("app", "Chrome Remote Desktop")])
        let launcher = Launcher(registry: PluginRegistry([BrowsersPlugin(adapter: adapter), apps]))
        launcher.summon()
        launcher.setQuery("tabs")
        try await eventually { launcher.selectedResult?.command?.name == "Browser Tabs" }
        launcher.handle(.enter())
        try await eventually { launcher.results.map(\.result.title) == [Self.issues.title, Self.docs.title] }

        launcher.setQuery("chrome")

        try await eventually { launcher.results.map(\.result.title) == [Self.docs.title] }
    }

    // MARK: Permission to see a browser's tabs

    @Test(arguments: [BrowserPermission.notYetAsked, .denied])
    func aRunningBrowserKuzamilIsNotAllowedToControlIsNeverReadAndOffersAnAllowResult(permission: BrowserPermission) async throws {
        let adapter = FakeBrowserAdapter(safari: [browserWindow("w1", [Self.issues])], chrome: [browserWindow("1", [Self.docs])])
        adapter.setPermission(.safari, permission)
        let plugin = BrowsersPlugin(adapter: adapter)

        let batch = await lastBatch(plugin, Query(text: "a"))

        #expect(batch.leading.map(\.title) == ["Allow Kuzamil to see Safari's tabs"])
        #expect(batch.results.map(\.title) == [Self.docs.title])
        #expect(!adapter.calls.contains("read com.apple.Safari"))
        #expect(adapter.calls.contains("read com.google.Chrome"))
        let allow = try #require(batch.leading.first)
        #expect(allow.icon == .fileIcon(path: "/Applications/Safari.app"))
        #expect(allow.extraMatchFields == ["Safari", "tabs", "allow"])
    }

    static let allowSafari = "Allow Kuzamil to see Safari's tabs"

    @Test(arguments: [("safari", true), ("tabs", true), ("allow", true), ("issues", false)])
    @MainActor func atTheRootTheAllowResultShowsOnlyWhenTheQueryMatchesIt(text: String, shows: Bool) async throws {
        let adapter = FakeBrowserAdapter(safari: [], chrome: [browserWindow("1", [Self.issues])])
        adapter.setPermission(.safari, .denied)
        let launcher = Launcher(registry: PluginRegistry([BrowsersPlugin(adapter: adapter)]))

        launcher.summon()
        launcher.setQuery(text)
        try await eventually { adapter.calls.contains("read com.google.Chrome") && !launcher.results.isEmpty }
        try await settle()

        #expect(launcher.nonCommandResults.contains { $0.result.title == Self.allowSafari } == shows)
    }

    @Test @MainActor func inTheBrowserTabsScopeTheAllowResultIsAlwaysFirst() async throws {
        let adapter = FakeBrowserAdapter(safari: [], chrome: [browserWindow("1", [Self.issues, Self.docs])])
        adapter.setPermission(.safari, .notYetAsked)
        let launcher = Launcher(registry: PluginRegistry([BrowsersPlugin(adapter: adapter)]))
        launcher.summon()
        launcher.setQuery("tabs")
        try await eventually { launcher.selectedResult?.command?.name == "Browser Tabs" }
        launcher.handle(.enter())
        try await eventually { launcher.results.map(\.result.title) == [Self.allowSafari, Self.issues.title, Self.docs.title] }

        launcher.setQuery("kuzamil")

        try await eventually { launcher.results.map(\.result.title) == [Self.allowSafari, Self.issues.title] }
        #expect(launcher.selectedResult?.result.title == Self.allowSafari)
    }

    @Test func aBrowserThatIsNotRunningOffersNoAllowResultAndIsNeverAskedAbout() async {
        let adapter = FakeBrowserAdapter(safari: [browserWindow("w1", [Self.issues])]) // Chrome isn't running
        adapter.setPermission(.chrome, .denied)
        let plugin = BrowsersPlugin(adapter: adapter)

        let batch = await lastBatch(plugin, Query(text: "a"))

        #expect(batch.leading.isEmpty)
        #expect(!adapter.calls.contains("permission com.google.Chrome"))
    }

    @Test(arguments: [
        (BrowserPermission.notYetAsked, "Allow", "request com.apple.Safari"),
        (.denied, "Open Automation Settings", "automation settings"),
    ])
    func pickingTheAllowResultAsksForPermissionOrElseOpensAutomationSettingsAndDismisses(
        permission: BrowserPermission, label: String, call: String
    ) async throws {
        let adapter = FakeBrowserAdapter(safari: [browserWindow("w1", [Self.issues])])
        adapter.setPermission(.safari, permission)
        let plugin = BrowsersPlugin(adapter: adapter)
        let allow = try #require(await lastBatch(plugin, Query(text: "a")).leading.first)
        let action = try #require(allow.action(for: nil))

        let before = adapter.calls.count
        let outcome = await plugin.perform(allow, action: action)

        #expect(action.label == label)
        #expect(Array(adapter.calls.dropFirst(before)) == [call])
        #expect(outcome == .dismiss)
    }

    @Test func onceAllowedTheNextSummonReadsTheBrowsersTabsInsteadOfOfferingTheAllowResult() async {
        let adapter = FakeBrowserAdapter(safari: [browserWindow("w1", [Self.issues])])
        adapter.setPermission(.safari, .notYetAsked)
        let plugin = BrowsersPlugin(adapter: adapter)
        await plugin.summoned()
        #expect(await lastBatch(plugin, Query(text: "a")).leading.map(\.title) == [Self.allowSafari])
        await plugin.dismissed()

        adapter.setPermission(.safari, .allowed)
        await plugin.summoned()
        let batch = await lastBatch(plugin, Query(text: "a"))

        #expect(batch.leading.isEmpty)
        #expect(batch.results.map(\.title) == [Self.issues.title])
    }

    @Test func aBrowserWhosePermissionMacOSCantTellContributesNothingAndIsNeverRead() async {
        let adapter = FakeBrowserAdapter(safari: [browserWindow("w1", [Self.issues])], chrome: [browserWindow("1", [Self.docs])])
        adapter.quitDuringPermissionCheck(.safari)
        let plugin = BrowsersPlugin(adapter: adapter)

        let batch = await lastBatch(plugin, Query(text: "a"))

        #expect(batch.leading.isEmpty)
        #expect(batch.results.map(\.title) == [Self.docs.title])
        #expect(!adapter.calls.contains("read com.apple.Safari"))
    }

    @Test func theBrowsersPluginsDescriptionSaysOnlyEachSafariWindowsShownTabGroupIsVisible() {
        let plugin = BrowsersPlugin(adapter: FakeBrowserAdapter())

        #expect(plugin.description.contains("only the Tab Group each Safari window shows"))
    }
}
