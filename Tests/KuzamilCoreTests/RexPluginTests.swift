import Foundation
import KuzamilCore
import Testing

struct RexPluginTests {
    typealias F = RexFixture

    func rootResults(_ plugin: RexPlugin, _ text: String) async -> [Result] {
        var last: [Result] = []
        for await batch in plugin.results(for: Query(text: text)) { last = batch.results }
        return last
    }

    @Test func summoningRefreshesTheSnapshotWithLsInspectPerSessionAndThreeCallsPerFocusedPane() async {
        let rex = FakeRexRunner()
        let plugin = RexPlugin(runner: rex)

        await plugin.summoned()
        _ = await rootResults(plugin, "a")

        #expect(Set(rex.calls) == F.snapshotCalls)
        #expect(rex.calls.count == F.snapshotCalls.count)
        #expect(rex.calls.first == ["ls", "--json"])
    }

    @Test func eachSummonRefreshesTheSnapshotAgain() async {
        let rex = FakeRexRunner()
        let plugin = RexPlugin(runner: rex)

        await plugin.summoned()
        _ = await rootResults(plugin, "a")
        await plugin.dismissed()
        rex.answer(["ls", "--json"], with: F.ok(#"{"sessions":[]}"#))
        await plugin.summoned()
        let results = await rootResults(plugin, "a")

        #expect(rex.calls.filter { $0 == ["ls", "--json"] }.count == 2)
        #expect(results.isEmpty)
    }

    @Test func sessionsAndTabsAreRootResultsKeyedByRexsIdsAndPanesAreNot() async {
        let plugin = RexPlugin(runner: FakeRexRunner())

        let results = await rootResults(plugin, "a")

        #expect(plugin.answersAtRoot)
        #expect(results.map(\.id) == [F.lagoon, F.shellTab, F.claudeTab, F.api, F.apiTab])
        #expect(!results.contains { $0.id.hasPrefix("block:") })
    }

    @Test func aSessionIsTitledByItsLabel() async throws {
        let results = await rootResults(RexPlugin(runner: FakeRexRunner()), "a")
        let session = try #require(results.first { $0.id == F.lagoon })

        #expect(session.title == "twilight-lagoon")
        #expect(session.action(for: nil)?.label == "Go to Session")
    }

    @Test func aTabIsTitledByItsFocusedPanesTitleAndMatchesOnSessionLabelTabLabelAndPaneTitle() async throws {
        let results = await rootResults(RexPlugin(runner: FakeRexRunner()), "a")
        let tab = try #require(results.first { $0.id == F.claudeTab })

        #expect(tab.title == "Implement the Rex Plugin")
        #expect(tab.subtitle == "twilight-lagoon · ~/Code/kuzamil")
        #expect(Set(tab.extraMatchFields) == ["twilight-lagoon", "Window d0ef4d49", "Implement the Rex Plugin"])
        #expect(tab.action(for: nil)?.label == "Go to Tab")
    }

    @Test func aTabWhosePaneHasNoTitleIsTitledByItsLabel() async throws {
        let results = await rootResults(RexPlugin(runner: FakeRexRunner()), "a")
        let tab = try #require(results.first { $0.id == F.shellTab })

        #expect(tab.title == "Window 922ba9ab")
        #expect(tab.subtitle == "twilight-lagoon · ~")
    }

    @Test(arguments: [
        ("working", StateBadge(label: "working", tone: .working)),
        ("blocked", StateBadge(label: "blocked", tone: .blocked)),
        ("done", StateBadge(label: "done", tone: .done)),
    ])
    func aTabRunningClaudeShowsItsStateFromProgramStatus(state: String, badge: StateBadge) async throws {
        let rex = FakeRexRunner()
        rex.answer(F.block(F.lagoon, F.claudeBlock, "program_status"), with: F.ok(F.claudeStatus(state)))

        let results = await rootResults(RexPlugin(runner: rex), "a")

        #expect(results.first { $0.id == F.claudeTab }?.badge == badge)
    }

    @Test func idleClaudeOtherProgramsAndPlainShellsShowNoBadge() async {
        let rex = FakeRexRunner()
        rex.answer(F.block(F.lagoon, F.claudeBlock, "program_status"), with: F.ok(F.claudeStatus("idle")))
        rex.answer(F.block(F.api, F.apiBlock, "program_status"), with: F.ok(
            #"{"records":[{"state":"working","app":"some-build-tool","updated_at":"2026-12-07T15:17:38-06:00"}]}"#
        ))

        let results = await rootResults(RexPlugin(runner: rex), "a")

        #expect(results.allSatisfy { $0.badge == nil })
    }

    @Test @MainActor func typingFiltersTheSnapshotLocallyWithoutRunningRexPerKeystroke() async throws {
        let rex = FakeRexRunner()
        let launcher = Launcher(registry: PluginRegistry([RexPlugin(runner: rex)]))

        launcher.summon()
        launcher.setQuery("t")
        try await eventually { !launcher.results.isEmpty }
        launcher.setQuery("tw")
        launcher.setQuery("twi")
        try await eventually { launcher.results.count == 3 }
        try await settle()

        // The session by its label, and both its tabs by their session label.
        #expect(launcher.results.map(\.result.id) == [F.lagoon, F.shellTab, F.claudeTab])
        #expect(rex.calls.count == F.snapshotCalls.count)
    }
}
