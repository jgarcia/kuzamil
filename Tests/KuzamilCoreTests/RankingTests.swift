import KuzamilCore
import Testing

/// How the Launcher ranks Results at the Root, driven through fake Plugins.
@MainActor
struct RankingTests {
    /// Summons a Launcher over `plugins`, types `text`, and returns the titles it shows.
    func titles(for text: String, from plugins: [FakePlugin]) async throws -> [String] {
        let launcher = Launcher(registry: PluginRegistry(plugins))
        launcher.summon()
        launcher.setQuery(text)
        try await eventually { !launcher.results.isEmpty }
        try await settle()
        return launcher.results.map(\.result.title)
    }

    func titles(for text: String, from results: [Result]) async throws -> [String] {
        try await titles(for: text, from: [FakePlugin(results: results)])
    }

    @Test func exactBeatsPrefixBeatsWordStartBeatsSubstring() async throws {
        let shown = try await titles(for: "code", from: [
            result("substring", "Barcodes"),
            result("word-start", "Visual Studio Code"),
            result("prefix", "Codex"),
            result("exact", "Code"),
        ])

        #expect(shown == ["Code", "Codex", "Visual Studio Code", "Barcodes"])
    }

    @Test func anExtraFieldHitRanksOneTierBelowTheSameHitOnTheTitle() async throws {
        let shown = try await titles(for: "sandbox", from: [
            Result(id: "extra-prefix", title: "zsh", extraMatchFields: ["other", "sandbox session"], actions: .available(primary: Action(id: "open", label: "Open"))),
            result("title-word-start", "my sandbox notes"),
            Result(id: "extra-exact", title: "fish", extraMatchFields: ["sandbox"], actions: .available(primary: Action(id: "open", label: "Open"))),
            result("title-prefix", "sandboxes"),
            Result(id: "extra-substring", title: "bash", extraMatchFields: ["mysandbox"], actions: .available(primary: Action(id: "open", label: "Open"))),
            result("title-substring", "notsandboxed"),
        ])

        // Extra exact ties with title prefix, extra prefix with title word-start, and so on; the
        // shorter title wins each tie. An extra substring ranks below every title hit.
        #expect(shown == ["fish", "sandboxes", "zsh", "my sandbox notes", "notsandboxed", "bash"])
    }

    @Test func tiesGoToTheShorterTitleThenAlphabetically() async throws {
        let shown = try await titles(for: "note", from: [
            result("c", "Notes Pro"),
            result("b", "Notebook"),
            result("a", "Notes"),
            result("d", "Notary"), // no match
            result("e", "Noteapp"),
        ])

        #expect(shown == ["Notes", "Noteapp", "Notebook", "Notes Pro"])
    }

    @Test func initialsAndWordStartsMatchAtTheWordStartTier() async throws {
        let shown = try await titles(for: "vsc", from: [
            result("substring", "dvscan"),
            result("initials", "Visual Studio Code"),
            result("prefix", "vscode-helper"),
        ])
        let report = try await titles(for: "rep", from: [result("report", "q3-report"), result("other", "Preview")])

        #expect(shown == ["vscode-helper", "Visual Studio Code", "dvscan"])
        #expect(report == ["q3-report"])
    }

    @Test func scatteredMatchesAreDropped() async throws {
        let plugin = FakePlugin(results: [result("safari", "Safari"), result("vscode", "Visual Studio Code"), result("marker", "sfri")])

        let shown = try await titles(for: "sfri", from: [plugin])
        let initials = try await titles(for: "vsd", from: [plugin, FakePlugin(id: "marker", results: [result("vsd", "vsd")])])

        #expect(shown == ["sfri"])
        #expect(initials == ["vsd"])
    }

    @Test func matchingIgnoresCaseAndAccents() async throws {
        let shown = try await titles(for: "cafe", from: [
            result("accented", "Café"),
            result("upper", "CAFETERIA"),
            result("tea", "Tea House"),
        ])
        let accentedQuery = try await titles(for: "RÉSUMÉ", from: [result("resume", "resume.pdf")])

        #expect(shown == ["Café", "CAFETERIA"])
        #expect(accentedQuery == ["resume.pdf"])
    }

    @Test func atMostThirtyResultsAreShownTheBestRanked() async throws {
        // Titles "item 10" ... "item 49": all prefix hits of equal length, so alphabetical decides.
        let many = (10..<50).reversed().map { result("\($0)", "item \($0)") }

        let shown = try await titles(for: "item", from: many)

        #expect(shown == (10..<40).map { "item \($0)" })
    }
}
