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
}
