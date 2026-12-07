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

        // The longest stored query that "note" extends wins.
        try await pick("Notebook", for: "no", in: launcher)
        #expect(try await titles(for: "note", in: launcher) == ["Notebook", "Notes", "Notepad"])
        #expect(try await titles(for: "n", in: launcher).first == "Notepad")
    }
}
