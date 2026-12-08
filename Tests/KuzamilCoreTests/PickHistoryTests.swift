import Foundation
import KuzamilCore
import Testing

/// A clock the tests move by hand.
@MainActor
final class FakeClock {
    var now = Date(timeIntervalSinceReferenceDate: 800_000_000)

    func advance(days: Double) { now += days * 24 * 60 * 60 }
}

/// How the Launcher learns from picks, driven through fake Plugins with an in-memory history.
@MainActor
struct PickHistoryTests {
    let clock = FakeClock()

    func makeHistory(file: URL? = nil) -> PickHistory {
        let clock = clock
        return PickHistory(file: file, clock: { clock.now })
    }

    /// Summons, types `text`, waits for Results and returns the titles shown.
    func titles(for text: String, in launcher: Launcher) async throws -> [String] {
        if launcher.isOpen { launcher.dismiss() }
        launcher.summon()
        launcher.setQuery(text)
        try await eventually("results for \(text)") { !launcher.results.isEmpty }
        try await settle()
        return launcher.results.map(\.result.title)
    }

    /// Summons, types `text`, selects the Result titled `title` and picks it with ↩.
    func pick(_ title: String, for text: String, in launcher: Launcher) async throws {
        _ = try await titles(for: text, in: launcher)
        while launcher.selectedResult?.result.title != title { launcher.handle(.down) }
        launcher.handle(.enter())
        try await eventually("dismissed after picking \(title)") { !launcher.isOpen }
    }

    @Test func theResultLastPickedForAQueryComesFirstNextTime() async throws {
        let plugin = FakePlugin(results: [result("term", "Terminal"), result("tex", "TextEdit")])
        let launcher = Launcher(registry: PluginRegistry([plugin]), history: makeHistory())

        #expect(try await titles(for: "te", in: launcher) == ["Terminal", "TextEdit"])
        try await pick("TextEdit", for: "te", in: launcher)

        #expect(try await titles(for: "te", in: launcher) == ["TextEdit", "Terminal"])
    }

    @Test func aPickForAQueryAlsoAppliesToLongerQueriesThatExtendIt() async throws {
        let plugin = FakePlugin(results: [result("notes", "Notes"), result("pad", "Notepad"), result("book", "Notebook")])
        let launcher = Launcher(registry: PluginRegistry([plugin]), history: makeHistory())
        #expect(try await titles(for: "note", in: launcher) == ["Notes", "Notepad", "Notebook"])

        try await pick("Notepad", for: "n", in: launcher)
        #expect(try await titles(for: "note", in: launcher) == ["Notepad", "Notes", "Notebook"])

        // The longest stored query that "note" extends wins (and Notepad, picked once, beats Notes).
        try await pick("Notebook", for: "no", in: launcher)
        #expect(try await titles(for: "note", in: launcher) == ["Notebook", "Notepad", "Notes"])
        #expect(try await titles(for: "n", in: launcher).first == "Notepad")
    }

    var notes: FakePlugin {
        FakePlugin(results: [result("notes", "Notes"), result("pad", "Notepad"), result("book", "Notebook"), result("bank", "Banknote")])
    }

    @Test func resultsPickedMoreOftenRankHigherWithinTheirTierButNotAboveABetterTier() async throws {
        let launcher = Launcher(registry: PluginRegistry([notes]), history: makeHistory())
        // Picked under their full names, so no last pick applies to "note".
        for _ in 1...3 { try await pick("Banknote", for: "banknote", in: launcher) }
        try await pick("Notebook", for: "notebook", in: launcher)

        #expect(try await titles(for: "note", in: launcher) == ["Notebook", "Notes", "Notepad", "Banknote"])
    }

    /// Three picks of Notepad, then one of Notebook `daysLater`. Three picks halve to fewer than one
    /// after two half-lives (~28 days).
    @Test(arguments: [(10.0, "Notepad"), (30.0, "Notebook")])
    func picksFadeWithAHalfLifeOfAboutTwoWeeks(daysLater: Double, first: String) async throws {
        let launcher = Launcher(registry: PluginRegistry([notes]), history: makeHistory())
        for _ in 1...3 { try await pick("Notepad", for: "notepad", in: launcher) }
        clock.advance(days: daysLater)
        try await pick("Notebook", for: "notebook", in: launcher)

        #expect(try await titles(for: "note", in: launcher).first == first)
    }

    @Test(arguments: [Launcher.Key.enter(), .tab])
    func enteringACommandsScopeCountsAsAPick(key: Launcher.Key) async throws {
        let filesCommand = command("files", "Files", kind: .entersScope)
        let files = FakePlugin(id: "files", answersAtRoot: false, commands: [filesCommand])
        let root = FakePlugin(id: "root", results: [result("fig", "Figma"), result("fil", "Filmora")])
        let launcher = Launcher(registry: PluginRegistry([root, files]), history: makeHistory())
        #expect(try await titles(for: "fi", in: launcher) == ["Figma", "Files", "Filmora"])

        while launcher.selectedResult?.result.title != "Files" { launcher.handle(.down) }
        launcher.handle(key)
        try await eventually("entered Files") { launcher.breadcrumb == ["Files"] }

        #expect(try await titles(for: "fi", in: launcher) == ["Files", "Figma", "Filmora"])
    }

    @Test func aRunAtOnceCommandCountsAsAPick() async throws {
        let plugin = FakePlugin(results: [result("quiz", "Quizlet")], commands: [command("quit", "Quit Kuzamil")])
        let launcher = Launcher(registry: PluginRegistry([plugin]), history: makeHistory())
        #expect(try await titles(for: "qu", in: launcher) == ["Quizlet", "Quit Kuzamil"])

        try await pick("Quit Kuzamil", for: "qu", in: launcher)

        #expect(try await titles(for: "qu", in: launcher) == ["Quit Kuzamil", "Quizlet"])
    }

    @Test func aPickInsideAScopeIsLearned() async throws {
        let filesCommand = command("files", "Files", kind: .entersScope)
        let files = FakePlugin(
            id: "files", answersAtRoot: false, results: [result("a", "report-a.pdf"), result("b", "report-b.pdf")],
            commands: [filesCommand]
        )
        let launcher = Launcher(registry: PluginRegistry([files]), history: makeHistory())
        func titlesInFiles(for text: String) async throws -> [String] {
            launcher.summon()
            launcher.setQuery("files")
            try await eventually { launcher.selectedResult?.command != nil }
            launcher.handle(.tab)
            launcher.setQuery(text)
            try await eventually { launcher.results.count == 2 }
            return launcher.results.map(\.result.title)
        }
        #expect(try await titlesInFiles(for: "rep") == ["report-a.pdf", "report-b.pdf"])
        launcher.handle(.down)
        launcher.handle(.enter())
        try await eventually { !launcher.isOpen }

        #expect(try await titlesInFiles(for: "rep") == ["report-b.pdf", "report-a.pdf"])
    }

    /// A history file in a fresh temporary directory (which doesn't exist yet).
    func temporaryFile() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("kuzamil-tests-\(UUID().uuidString)")
            .appendingPathComponent("history.json")
    }

    @Test func historySurvivesReloadingTheStore() async throws {
        let file = temporaryFile()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let before = Launcher(registry: PluginRegistry([notes]), history: makeHistory(file: file))
        try await pick("Notebook", for: "n", in: before)
        try await pick("Notepad", for: "notepad", in: before)

        let after = Launcher(registry: PluginRegistry([notes]), history: makeHistory(file: file))

        // Notebook by last pick for "n", then Notepad by frecency.
        #expect(try await titles(for: "note", in: after) == ["Notebook", "Notepad", "Notes", "Banknote"])
    }

    @Test func picksThatHaveFadedBelowTheFloorArePrunedAtLaunch() async throws {
        let file = temporaryFile()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let before = Launcher(registry: PluginRegistry([notes]), history: makeHistory(file: file))
        try await pick("Notebook", for: "n", in: before)
        try await pick("Notepad", for: "notepad", in: before)
        let sizeBefore = try Data(contentsOf: file).count

        clock.advance(days: 365)
        let after = Launcher(registry: PluginRegistry([notes]), history: makeHistory(file: file))

        // The last pick for "n" went with Notebook's entry.
        #expect(try await titles(for: "note", in: after) == ["Notes", "Notepad", "Notebook", "Banknote"])
        #expect(try Data(contentsOf: file).count < sizeBefore)
    }

    @Test func clearingForgetsEveryPickAndStaysCleared() async throws {
        let file = temporaryFile()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let history = makeHistory(file: file)
        let launcher = Launcher(registry: PluginRegistry([notes]), history: history)
        try await pick("Notebook", for: "n", in: launcher)
        try await pick("Notepad", for: "notepad", in: launcher)

        history.clear()

        #expect(try await titles(for: "note", in: launcher) == ["Notes", "Notepad", "Notebook", "Banknote"])
        let reloaded = Launcher(registry: PluginRegistry([notes]), history: makeHistory(file: file))
        #expect(try await titles(for: "note", in: reloaded) == ["Notes", "Notepad", "Notebook", "Banknote"])
    }

    @Test func anActionCanDismissRememberingOtherResultsOfItsPluginAsPicked() async throws {
        let plugin = FakePlugin(results: [result("make", "Make a tab"), result("old", "tab one"), result("new", "tab two")])
        let launcher = Launcher(registry: PluginRegistry([plugin]), history: makeHistory())
        #expect(try await titles(for: "tab", in: launcher) == ["tab one", "tab two", "Make a tab"])

        plugin.outcome = .dismissRemembering(["new"])
        try await pick("Make a tab", for: "make", in: launcher)

        // "tab two" was never picked from the list, but now outranks "tab one" by frecency.
        #expect(try await titles(for: "tab", in: launcher) == ["tab two", "tab one", "Make a tab"])
    }
}
