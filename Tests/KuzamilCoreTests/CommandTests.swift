import KuzamilCore
import Testing

@MainActor
struct CommandTests {
    @Test func commandsAreRankedAtTheRootByNameUsingTheSameTiersAsResults() async throws {
        let plugin = FakePlugin(
            results: [result("rust", "Rust Docs")],
            commands: [command("run", "Run in Rex"), command("ask", "Ask Claude"), command("trun", "Truncate")]
        )
        let launcher = Launcher(registry: PluginRegistry([plugin]))

        launcher.summon()
        launcher.setQuery("ru")

        try await eventually { launcher.results.count == 3 }
        // Prefix matches (shorter title first), then substring; "Ask Claude" doesn't match.
        #expect(launcher.results.map(\.result.title) == ["Rust Docs", "Run in Rex", "Truncate"])
        #expect(launcher.results[1].result.icon == .symbol(name: "gear"))
    }
}
