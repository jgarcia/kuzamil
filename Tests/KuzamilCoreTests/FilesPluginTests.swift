import Foundation
import KuzamilCore
import Testing

final class FakeSpotlight: SpotlightQuery, @unchecked Sendable {
    private let lock = NSLock()
    private let items: [SpotlightItem]
    private var _searches: [(text: String, folder: String)] = []

    /// Answers every name query with all of `items`, matching or not, so the Plugin's own filtering shows.
    init(_ items: [SpotlightItem]) { self.items = items }

    var searches: [(text: String, folder: String)] { lock.withLock { _searches } }

    func items(namesContaining text: String, in folder: String) async -> [SpotlightItem] {
        lock.withLock { _searches.append((text, folder)) }
        return items
    }
}

final class FakeWorkspace: FileWorkspace, @unchecked Sendable {
    private let lock = NSLock()
    private var _opened: [String] = []

    var opened: [String] { lock.withLock { _opened } }

    func open(path: String) async { lock.withLock { _opened.append(path) } }
}

func item(_ path: String) -> SpotlightItem {
    SpotlightItem(path: path, name: (path as NSString).lastPathComponent)
}

struct FilesPluginTests {
    static let home = "/Users/me"
    let workspace = FakeWorkspace()

    func plugin(_ items: [SpotlightItem]) -> (FilesPlugin, FakeSpotlight) {
        let spotlight = FakeSpotlight(items)
        return (FilesPlugin(spotlight: spotlight, workspace: workspace, homeFolder: Self.home), spotlight)
    }

    func scopeResults(_ plugin: FilesPlugin, _ text: String) async -> [Result] {
        var last: [Result] = []
        let scope = ScopeTarget(pluginID: plugin.id, commandID: "files")
        for await batch in plugin.results(for: Query(text: text, scope: scope)) { last = batch.results }
        return last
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

    @Test func anEmptyQueryDoesNotSearch() async {
        let (plugin, spotlight) = plugin([item("/Users/me/report.txt")])

        let results = await scopeResults(plugin, "")

        #expect(results.isEmpty)
        #expect(spotlight.searches.isEmpty)
    }

    @Test func returnOpensTheFileInItsDefaultAppAndDismisses() async throws {
        let (plugin, _) = plugin([item("/Users/me/Documents/report.txt")])
        let report = try #require(await scopeResults(plugin, "rep").first)

        let outcome = await plugin.perform(report, action: try #require(report.action(for: nil)))

        #expect(workspace.opened == ["/Users/me/Documents/report.txt"])
        #expect(outcome == .dismiss)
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
}
