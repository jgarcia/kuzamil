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

    @Test func aCommandIsAlsoFoundByOtherWordsItAnswersToOneTierBelowItsName() async throws {
        let restart = Command(id: "restart", name: "Restart", extraMatchFields: ["reboot"], kind: .runsAtOnce)
        let plugin = FakePlugin(results: [result("rebase", "Rebase Helper")], commands: [restart])
        let launcher = Launcher(registry: PluginRegistry([plugin]))

        launcher.summon()
        launcher.setQuery("reb")

        try await eventually { launcher.results.count == 2 }
        // A prefix hit on the other word ranks one tier below a prefix hit on a title.
        #expect(launcher.results.map(\.result.title) == ["Rebase Helper", "Restart"])
        #expect(launcher.results[1].command == restart)
    }

    @Test func pickingARunAtOnceCommandRunsItAndFollowsThePluginsOutcome() async throws {
        let plugin = FakePlugin(results: [result("quick", "Quicktime")], commands: [command("quit", "Quit Kuzamil")])
        let launcher = Launcher(registry: PluginRegistry([plugin]))

        launcher.summon()
        launcher.setQuery("quit")
        try await eventually { launcher.selectedResult?.command != nil }
        launcher.handle(.enter())
        try await eventually { !launcher.isOpen }

        #expect(plugin.ran == ["quit"])
        #expect(plugin.performed.isEmpty)
    }

    @Test func aCommandOfAPluginThatOnlyAnswersInsideItsScopesStillMatchesAtTheRoot() async throws {
        let plugin = FakePlugin(answersAtRoot: false, commands: [command("files", "Files", kind: .entersScope)])
        let launcher = Launcher(registry: PluginRegistry([plugin]))

        launcher.summon()
        launcher.setQuery("fil")
        try await eventually { !launcher.results.isEmpty }

        #expect(launcher.results.map(\.result.title) == ["Files"])
        #expect(plugin.terminatedQueries.isEmpty) // never asked for Root Results
    }

    @Test func aCommandThatDoesNotAppearAtTheRootIsNotMatchedThereButItsScopeCanStillBeEntered() async throws {
        let hidden = Command(id: "pick", name: "Pick Session", appearsAtRoot: false, kind: .entersScope)
        let plugin = FakePlugin(
            answersAtRoot: false, results: [result("a", "a")],
            commands: [command("run", "Pick it", kind: .entersScope), hidden]
        )
        plugin.outcome = .enterScope(ScopeTarget(pluginID: "fake", commandID: "pick"))
        let launcher = Launcher(registry: PluginRegistry([plugin]))

        launcher.summon()
        launcher.setQuery("pick")
        try await eventually { !launcher.results.isEmpty }
        try await settle()
        #expect(launcher.results.map(\.result.title) == ["Pick it"])

        launcher.handle(.tab)
        launcher.setQuery("a")
        try await eventually { !launcher.results.isEmpty }
        launcher.handle(.enter())
        try await eventually { launcher.breadcrumb == ["Pick it", "Pick Session"] }
    }
}
