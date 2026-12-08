import Foundation
import KuzamilCore
import Testing

final class FakeSpotlight: SpotlightQuery, @unchecked Sendable {
    private let lock = NSLock()
    private let items: [SpotlightItem]
    private let recent: [SpotlightItem]
    private let status: SpotlightStatus
    private var _searches: [(text: String, folder: String)] = []
    private var _recentFolders: [String] = []

    /// Answers every name query with all of `items`, matching or not, and the recently used query
    /// with all of `recent`, in the order given, so the Plugin's own filtering and ordering show.
    init(_ items: [SpotlightItem], recent: [SpotlightItem] = [], status: SpotlightStatus = .ready) {
        self.items = items
        self.recent = recent
        self.status = status
    }

    var searches: [(text: String, folder: String)] { lock.withLock { _searches } }
    var recentFolders: [String] { lock.withLock { _recentFolders } }

    func items(namesContaining text: String, in folder: String) async -> [SpotlightItem] {
        lock.withLock { _searches.append((text, folder)) }
        return items
    }

    func recentlyUsedItems(in folder: String) async -> [SpotlightItem] {
        lock.withLock { _recentFolders.append(folder) }
        return recent
    }

    func status(of folder: String) async -> SpotlightStatus { status }
}

final class FakeWorkspace: FileWorkspace, @unchecked Sendable {
    private let lock = NSLock()
    private var _opened: [String] = []
    private var _revealed: [String] = []
    private var _copied: [String] = []

    var opened: [String] { lock.withLock { _opened } }
    var revealed: [String] { lock.withLock { _revealed } }
    var copied: [String] { lock.withLock { _copied } }

    func open(path: String) async { lock.withLock { _opened.append(path) } }
    func revealInFinder(path: String) async { lock.withLock { _revealed.append(path) } }
    func copyToClipboard(_ text: String) async { lock.withLock { _copied.append(text) } }
}

func item(_ path: String, lastUsed: Date? = nil, isFolder: Bool = false) -> SpotlightItem {
    SpotlightItem(path: path, name: (path as NSString).lastPathComponent, lastUsed: lastUsed, isFolder: isFolder)
}

struct FilesPluginTests {
    static let home = "/Users/me"
    let workspace = FakeWorkspace()

    func plugin(
        _ items: [SpotlightItem], recent: [SpotlightItem] = [], status: SpotlightStatus = .ready
    ) -> (FilesPlugin, FakeSpotlight) {
        let spotlight = FakeSpotlight(items, recent: recent, status: status)
        return (FilesPlugin(spotlight: spotlight, workspace: workspace, homeFolder: Self.home), spotlight)
    }

    func scopeBatch(_ plugin: FilesPlugin, _ text: String) async -> ResultBatch? {
        var last: ResultBatch?
        let scope = ScopeTarget(pluginID: plugin.id, commandID: "files")
        for await batch in plugin.results(for: Query(text: text, scope: scope)) { last = batch }
        return last
    }

    func scopeResults(_ plugin: FilesPlugin, _ text: String) async -> [Result] {
        await scopeBatch(plugin, text)?.results ?? []
    }

    @Test func offersAFilesCommandThatEntersTheFilesScopeAndDoesNotAnswerAtTheRoot() {
        let (plugin, _) = plugin([])

        #expect(!plugin.answersAtRoot)
        #expect(plugin.commands.map(\.name) == ["Files"])
        #expect(plugin.commands.first?.kind == .entersScope)
        #expect(plugin.commands.first?.placeholder == "Search files…")
    }

    @Test func searchesNamesInTheHomeFolderAndShowsFilesAndFoldersAsResultsKeyedByPath() async throws {
        let (plugin, spotlight) = plugin([item("/Users/me/Documents/q3-report.pdf"), item("/Users/me/Reports")])

        let results = await scopeResults(plugin, "rep")

        #expect(spotlight.searches.map(\.text) == ["rep"])
        #expect(spotlight.searches.map(\.folder) == [Self.home])
        #expect(results.map(\.id) == ["/Users/me/Documents/q3-report.pdf", "/Users/me/Reports"])
        let report = try #require(results.first)
        #expect(report.title == "q3-report.pdf")
        #expect(report.subtitle == "~/Documents")
        #expect(report.icon == .fileIcon(path: "/Users/me/Documents/q3-report.pdf"))
        #expect(results.last?.subtitle == "~")
    }

    @Test func matchesNamesIgnoringCaseAndAccentsAnywhereInTheName() async {
        let (plugin, _) = plugin([
            item("/Users/me/Café Menu.pdf"),
            item("/Users/me/MyCAFE.txt"),
            item("/Users/me/Cafe/notes.txt"), // only the folder's name matches, not this file's
            item("/Users/me/tea.txt"),
        ])

        let results = await scopeResults(plugin, "cafe")

        #expect(results.map(\.title) == ["Café Menu.pdf", "MyCAFE.txt"])
    }

    @Test func leavesOutLibraryHiddenItemsBundleContentsAndApplications() async {
        let (plugin, _) = plugin([
            item("/Users/me/Library/Caches/report.db"),
            item("/Users/me/.config/report.toml"),
            item("/Users/me/.report"),
            item("/Users/me/Projects/Tool.app/Contents/Resources/report.txt"),
            item("/Users/me/Projects/Thing.bundle/report.plist"),
            item("/Users/me/Applications/Reporter.app"),
            item("/Users/me/Documents/report.txt"),
            item("/Users/me/LibraryNotes/report.md"),
        ])

        let results = await scopeResults(plugin, "report")

        #expect(results.map(\.id) == ["/Users/me/Documents/report.txt", "/Users/me/LibraryNotes/report.md"])
    }

    @Test func anEmptyQueryListsRecentlyUsedFilesMostRecentFirstAsAPreOrderedBatch() async throws {
        let day: TimeInterval = 86_400
        let (plugin, spotlight) = plugin([item("/Users/me/report.txt")], recent: [
            item("/Users/me/Documents/old.txt", lastUsed: Date(timeIntervalSince1970: 1 * day)),
            item("/Users/me/Library/Caches/cache.db", lastUsed: Date(timeIntervalSince1970: 9 * day)),
            item("/Users/me/newest.md", lastUsed: Date(timeIntervalSince1970: 5 * day)),
            item("/Users/me/Desktop/middle.pdf", lastUsed: Date(timeIntervalSince1970: 3 * day)),
        ])

        let batch = try #require(await scopeBatch(plugin, ""))

        #expect(batch.isPreOrdered)
        #expect(batch.results.map(\.id) == ["/Users/me/newest.md", "/Users/me/Desktop/middle.pdf", "/Users/me/Documents/old.txt"])
        #expect(batch.results.first?.subtitle == "~")
        #expect(spotlight.recentFolders == [Self.home])
        #expect(spotlight.searches.isEmpty) // no name search for an empty query
    }

    @Test func aNameSearchIsNotPreOrderedSoTheLauncherRanksIt() async throws {
        let (plugin, _) = plugin([item("/Users/me/report.txt")])

        let batch = try #require(await scopeBatch(plugin, "rep"))

        #expect(!batch.isPreOrdered)
    }

    @Test func returnOpensTheFileInItsDefaultAppAndDismisses() async throws {
        let (plugin, _) = plugin([item("/Users/me/Documents/report.txt")])
        let report = try #require(await scopeResults(plugin, "rep").first)

        let outcome = await plugin.perform(report, action: try #require(report.action(for: nil)))

        #expect(workspace.opened == ["/Users/me/Documents/report.txt"])
        #expect(outcome == .dismiss)
    }

    @Test func aQueryWithNoMatchesSaysNoFilesMatch() async throws {
        let (plugin, _) = plugin([item("/Users/me/notes.txt"), item("/Users/me/Library/report.db")])

        let results = await scopeResults(plugin, "report")

        #expect(results.map(\.title) == ["No files match"])
        #expect(results.allSatisfy { $0.isInformational })
    }

    @Test func whenSpotlightIsOffItSaysSoInsteadOfSearching() async throws {
        let (plugin, spotlight) = plugin([item("/Users/me/report.txt")], recent: [item("/Users/me/notes.txt")], status: .off)

        let searched = await scopeResults(plugin, "rep")
        let recent = await scopeResults(plugin, "")

        for results in [searched, recent] {
            #expect(results.map(\.title) == ["Spotlight is off"])
            #expect(results.allSatisfy { $0.isInformational })
        }
        #expect(spotlight.searches.isEmpty && spotlight.recentFolders.isEmpty)
    }

    @Test func whileSpotlightIsIndexingItSaysSoAlongsideWhatItFound() async throws {
        let (plugin, _) = plugin([item("/Users/me/report.txt")], recent: [item("/Users/me/notes.txt")], status: .indexing)

        let searched = await scopeResults(plugin, "rep")
        let missed = await scopeResults(plugin, "zzz")
        let recent = await scopeResults(plugin, "")

        #expect(searched.map(\.title) == ["Spotlight is still indexing your home folder", "report.txt"])
        #expect(searched.first?.isInformational == true)
        #expect(missed.map(\.title) == ["Spotlight is still indexing your home folder", "No files match"])
        #expect(recent.map(\.title) == ["Spotlight is still indexing your home folder", "notes.txt"])
    }

    @Test func anEmptyRecentListIsNotANoMatch() async throws {
        let (plugin, _) = plugin([])

        let results = await scopeResults(plugin, "")

        #expect(results.isEmpty)
    }

    @Test func commandReturnRevealsTheFileInFinderAndDismisses() async throws {
        let (plugin, _) = plugin([item("/Users/me/Documents/report.txt")])
        let report = try #require(await scopeResults(plugin, "rep").first)
        let reveal = try #require(report.action(for: .command))

        let outcome = await plugin.perform(report, action: reveal)

        #expect(reveal.label == "Reveal in Finder")
        #expect(workspace.revealed == ["/Users/me/Documents/report.txt"])
        #expect(workspace.opened.isEmpty && workspace.copied.isEmpty)
        #expect(outcome == .dismiss)
    }

    @Test func optionReturnCopiesThePathAndDismisses() async throws {
        let (plugin, _) = plugin([item("/Users/me/Documents/report.txt")])
        let report = try #require(await scopeResults(plugin, "rep").first)
        let copy = try #require(report.action(for: .option))

        let outcome = await plugin.perform(report, action: copy)

        #expect(copy.label == "Copy Path")
        #expect(workspace.copied == ["/Users/me/Documents/report.txt"])
        #expect(workspace.opened.isEmpty && workspace.revealed.isEmpty)
        #expect(outcome == .dismiss)
    }

    @Test @MainActor func enteringTheFilesScopeShowsRecentFilesInOrderAndNoMatchIsNeverSelected() async throws {
        let (plugin, _) = plugin([item("/Users/me/zzz.txt")], recent: [
            item("/Users/me/b.txt", lastUsed: Date(timeIntervalSince1970: 1)),
            item("/Users/me/a.txt", lastUsed: Date(timeIntervalSince1970: 2)),
        ])
        let launcher = Launcher(registry: PluginRegistry([plugin]))
        launcher.summon()
        launcher.setQuery("files")
        try await eventually { launcher.selectedResult?.command != nil }
        launcher.handle(.enter())

        try await eventually { launcher.results.count == 2 }
        #expect(launcher.results.map(\.result.title) == ["a.txt", "b.txt"])

        launcher.setQuery("nothing")
        try await eventually { launcher.results.map(\.result.title) == ["No files match"] }
        launcher.handle(.down)
        launcher.handle(.enter())
        try await settle()
        #expect(launcher.selection == nil)
        #expect(launcher.isOpen && workspace.opened.isEmpty)
    }

    @Test @MainActor func filesAreFoundAndOpenedInsideTheFilesScope() async throws {
        let (plugin, _) = plugin([item("/Users/me/Documents/report.txt")])
        let launcher = Launcher(registry: PluginRegistry([plugin]))

        launcher.summon()
        launcher.setQuery("rep")
        try await settle()
        #expect(launcher.results.isEmpty) // Files doesn't answer at the Root
        launcher.setQuery("files")
        try await eventually { launcher.selectedResult?.command != nil }
        launcher.handle(.enter())
        try await eventually { launcher.placeholder == "Search files…" }
        launcher.setQuery("rep")
        try await eventually { !launcher.results.isEmpty }
        launcher.handle(.enter())
        try await eventually { !launcher.isOpen }

        #expect(workspace.opened == ["/Users/me/Documents/report.txt"])
    }

    // MARK: Handing off to Run in Rex

    @Test func controlReturnOnAFileEntersRunInRexWorkingInItsFolder() async throws {
        let (plugin, _) = plugin([item("/Users/me/Documents/Work/report.txt")])
        let report = try #require(await scopeResults(plugin, "rep").first)
        let handOff = try #require(report.action(for: .control))

        let outcome = await plugin.perform(report, action: handOff)

        #expect(handOff.label == "Run in Rex…")
        #expect(handOff.handsOffTo == "rex")
        #expect(outcome == .enterScope(ScopeTarget(
            pluginID: "rex", commandID: "run-in-rex", parameters: ["cwd": "/Users/me/Documents/Work"],
            parameterText: "~/Documents/Work"
        )))
        #expect(workspace.opened.isEmpty && workspace.revealed.isEmpty && workspace.copied.isEmpty)
    }

    @Test func controlReturnOnAFolderEntersRunInRexWorkingInTheFolderItself() async throws {
        let (plugin, _) = plugin([item("/Users/me/Documents/Work", isFolder: true)])
        let work = try #require(await scopeResults(plugin, "work").first)

        let outcome = await plugin.perform(work, action: try #require(work.action(for: .control)))

        #expect(outcome == .enterScope(ScopeTarget(
            pluginID: "rex", commandID: "run-in-rex", parameters: ["cwd": "/Users/me/Documents/Work"],
            parameterText: "~/Documents/Work"
        )))
    }

    /// The real Files and Rex Plugins in a Launcher, with a fake Spotlight and `rex`.
    @MainActor
    func launcherWithRex(rexIsOn: Bool, rex: FakeRexRunner = FakeRexRunner()) -> Launcher {
        let (files, _) = plugin([item("/Users/me/Documents/Work/report.txt")])
        let rexPlugin = RexPlugin(runner: rex, homeFolder: Self.home)
        let launcher = Launcher(registry: PluginRegistry([files, rexPlugin], isTurnedOn: { $0 != "rex" || rexIsOn }))
        launcher.summon()
        return launcher
    }

    @MainActor
    func findReport(_ launcher: Launcher) async throws {
        launcher.setQuery("files")
        try await eventually { launcher.selectedResult?.command?.id == "files" }
        launcher.handle(.enter())
        try await eventually { launcher.breadcrumb == ["Files"] }
        launcher.setQuery("rep")
        try await eventually { launcher.selectedResult?.result.title == "report.txt" }
    }

    @Test @MainActor func controlReturnLandsInRunInRexWhichRunsInTheFilesFolderAndKeepsItsKeys() async throws {
        let rex = FakeRexRunner()
        let run = ["run", "-s", RexFixture.lagoon, "-c", "/Users/me/Documents/Work"] + RexCommandTests.shell("ls")
        rex.answer(run, with: RexFixture.ok(RexFixture.ranInNewTab))
        let launcher = launcherWithRex(rexIsOn: true, rex: rex)
        try await findReport(launcher)

        launcher.handle(.enter(.control))

        try await eventually { launcher.breadcrumb.count == 2 }
        #expect(launcher.breadcrumb == ["Files", "Run in Rex · ~/Documents/Work"])
        #expect(launcher.query == "")
        launcher.setQuery("ls")
        try await eventually { launcher.selectedResult?.result.title == "Run `ls`" }
        let shown = try #require(launcher.selectedResult?.result)
        #expect(shown.action(for: .command)?.label == "Run in Split")
        #expect(shown.action(for: .option)?.label == "Run in Session…")
        launcher.handle(.enter())
        try await eventually { !launcher.isOpen }
        #expect(rex.calls.contains(run))
    }

    @Test @MainActor func controlReturnIsNotOfferedWhenRexIsOff() async throws {
        let launcher = launcherWithRex(rexIsOn: false)
        try await findReport(launcher)

        let report = try #require(launcher.selectedResult?.result)
        #expect(report.action(for: .control) == nil)
        #expect(report.action(for: .command)?.label == "Reveal in Finder")
        launcher.handle(.enter(.control))
        try await settle()
        #expect(launcher.beeps == 1)
        #expect(launcher.breadcrumb == ["Files"])
    }
}
