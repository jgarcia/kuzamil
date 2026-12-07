import Foundation
import KuzamilCore
import Testing

/// The secondary Actions on Rex sessions and tabs at the Root: ⌘↩ shows a session's tabs or a tab's
/// panes in a Scope, and ⌥↩ enters Run in Rex targeting the session or tab.
struct RexSessionActionTests {
    typealias F = RexFixture

    static let home = "/Users/me"

    func makePlugin(_ rex: FakeRexRunner, fronted: FrontingRecorder = FrontingRecorder()) -> RexPlugin {
        RexPlugin(runner: rex, homeFolder: Self.home, bringRexToFront: { fronted.record() })
    }

    func results(_ plugin: RexPlugin, _ text: String, in scope: ScopeTarget? = nil) async -> [Result] {
        var last: [Result] = []
        for await batch in plugin.results(for: Query(text: text, scope: scope)) { last = batch.results }
        return last
    }

    /// Performs the Action `modifier` picks on the Result `id` answered for `text` (in `scope`, or at the
    /// Root). Returns the outcome and the `rex` calls the Action made.
    func perform(
        _ id: String, modifier: Modifier?, text: String = "a", in scope: ScopeTarget? = nil,
        plugin: RexPlugin, rex: FakeRexRunner
    ) async throws -> (Outcome, [[String]]) {
        let result = try #require(await results(plugin, text, in: scope).first { $0.id == id })
        let before = rex.calls.count
        let outcome = await plugin.perform(result, action: try #require(result.action(for: modifier)))
        return (outcome, Array(rex.calls.dropFirst(before)))
    }

    // MARK: ⌘↩ tabs of a session

    static let lagoonTabs = ScopeTarget(
        pluginID: "rex", commandID: "tabs", parameters: ["session": F.lagoon], parameterText: "twilight-lagoon"
    )

    @Test func commandReturnOnASessionEntersItsTabsScopeWithItsLabelInTheBreadcrumb() async throws {
        let rex = FakeRexRunner()

        let (outcome, calls) = try await perform(F.lagoon, modifier: .command, plugin: makePlugin(rex), rex: rex)

        #expect(calls.isEmpty)
        #expect(outcome == .enterScope(Self.lagoonTabs))
    }

    @Test func theTabsScopeListsTheSessionsTabsAndIsNotAtTheRoot() async throws {
        let plugin = makePlugin(FakeRexRunner())
        let tabs = try #require(plugin.commands.first { $0.id == "tabs" })

        let shown = await results(plugin, "", in: Self.lagoonTabs)

        #expect(!tabs.appearsAtRoot)
        #expect(shown.map(\.id) == [F.shellTab, F.claudeTab])
        #expect(shown.map(\.title) == ["Window 922ba9ab", "Implement the Rex Plugin"])
        #expect(shown.first?.action(for: nil)?.label == "Go to Tab")
    }

    @Test func pickingATabInTheTabsScopeFocusesItAndDismisses() async throws {
        let rex = FakeRexRunner()
        rex.answer(["do", "session.select", "session_id=\(F.lagoon)"], with: F.ok(""))
        rex.answer(["focus", "-s", F.lagoon, F.shellTab], with: F.ok(""))
        let fronted = FrontingRecorder()

        let (outcome, calls) = try await perform(
            F.shellTab, modifier: nil, text: "", in: Self.lagoonTabs, plugin: makePlugin(rex, fronted: fronted), rex: rex
        )

        #expect(calls == [["do", "session.select", "session_id=\(F.lagoon)"], ["focus", "-s", F.lagoon, F.shellTab]])
        #expect(fronted.count == 1)
        #expect(outcome == .dismiss)
    }

    // MARK: ⌥↩ Run in Rex targeting a session or tab

    @Test func optionReturnOnASessionEntersRunInRexTargetingItWithItsLabelInTheBreadcrumb() async throws {
        let rex = FakeRexRunner()

        let (outcome, calls) = try await perform(F.api, modifier: .option, plugin: makePlugin(rex), rex: rex)

        #expect(calls.isEmpty)
        #expect(outcome == .enterScope(ScopeTarget(
            pluginID: "rex", commandID: "run-in-rex", parameters: ["session": F.api], parameterText: "api-server"
        )))
    }

    @Test func optionReturnOnATabEntersRunInRexTargetingItWithItsTitleInTheBreadcrumb() async throws {
        let rex = FakeRexRunner()

        let (outcome, calls) = try await perform(F.claudeTab, modifier: .option, plugin: makePlugin(rex), rex: rex)

        #expect(calls.isEmpty)
        #expect(outcome == .enterScope(ScopeTarget(
            pluginID: "rex", commandID: "run-in-rex", parameters: ["session": F.lagoon, "tab": F.claudeTab],
            parameterText: "Implement the Rex Plugin"
        )))
    }

    @Test @MainActor func optionReturnOnASessionLandsInRunInRexWithAnEmptyQueryAndRunsThere() async throws {
        let rex = FakeRexRunner()
        let run = ["run", "-s", F.api, "-c", "/tmp/api"] + ["--shell=none", "--keep-open", "--json", "--", "/bin/zsh", "-l", "-i", "-c", "ls"]
        rex.answer(run, with: F.ok(F.ranInNewTab))
        let launcher = Launcher(registry: PluginRegistry([makePlugin(rex)]))
        launcher.summon()
        launcher.setQuery("api-server")
        try await eventually("session selected") { launcher.selectedResult?.result.id == F.api }

        launcher.handle(.enter(.option))

        try await eventually("entered Run in Rex") { !launcher.breadcrumb.isEmpty }
        #expect(launcher.breadcrumb == ["Run in Rex · api-server"])
        #expect(launcher.query == "")
        #expect(launcher.placeholder == "Type a command…")
        launcher.setQuery("ls")
        try await eventually { !launcher.results.isEmpty }
        launcher.handle(.enter())
        try await eventually("dismissed") { !launcher.isOpen }
        #expect(rex.calls.contains(run))
    }
}
