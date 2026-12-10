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

    @Test func summoningListsTheHostsAndRefreshesTheSnapshotWithLsInspectPerSessionAndThreeCallsPerFocusedPane() async {
        let rex = FakeRexRunner()
        let plugin = RexPlugin(runner: rex)

        await plugin.summoned()
        _ = await rootResults(plugin, "a")

        #expect(Set(rex.calls) == F.snapshotCalls)
        #expect(rex.calls.count == F.snapshotCalls.count)
        #expect(rex.calls.filter { $0 != ["hosts", "--json"] }.first == ["ls", "--json"])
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
        #expect(tab.extraMatchFields == ["twilight-lagoon", "Window d0ef4d49"]) // the title matches as itself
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

    @Test func whenRexIsNotFoundTheOnlyResultIsAnInformationalOneSayingSo() async throws {
        let plugin = RexPlugin(runner: FakeRexRunner(installed: false))

        await plugin.summoned()
        let results = await rootResults(plugin, "rex")

        let info = try #require(results.first)
        #expect(results.count == 1)
        #expect(info.isInformational)
        #expect(info.title == "Rex not found")
        #expect(info.subtitle == "Install Rex to see its sessions and tabs here")
    }

    // MARK: Going to a session or tab

    func goTo(_ id: String, rex: FakeRexRunner, fronted: FrontingRecorder) async throws -> (Outcome, [[String]]) {
        let plugin = RexPlugin(runner: rex, bringRexToFront: { fronted.record() })
        let result = try #require(await rootResults(plugin, "a").first { $0.id == id })
        let before = rex.calls.count
        let outcome = await plugin.perform(result, action: try #require(result.action(for: nil)))
        return (outcome, Array(rex.calls.dropFirst(before)))
    }

    @Test func returnOnATabFrontsRexSelectsItsSessionFocusesTheTabAndDismisses() async throws {
        let rex = FakeRexRunner()
        rex.answer(["do", "session.select", "session_id=\(F.lagoon)"], with: F.ok(""))
        rex.answer(["focus", "-s", F.lagoon, F.claudeTab], with: F.ok(""))
        let fronted = FrontingRecorder()

        let (outcome, calls) = try await goTo(F.claudeTab, rex: rex, fronted: fronted)

        #expect(calls == [["do", "session.select", "session_id=\(F.lagoon)"], ["focus", "-s", F.lagoon, F.claudeTab]])
        #expect(fronted.count == 1)
        #expect(outcome == .dismiss)
    }

    @Test func returnOnASessionFrontsRexSelectsTheSessionAndDismisses() async throws {
        let rex = FakeRexRunner()
        rex.answer(["do", "session.select", "session_id=\(F.api)"], with: F.ok(""))
        let fronted = FrontingRecorder()

        let (outcome, calls) = try await goTo(F.api, rex: rex, fronted: fronted)

        #expect(calls == [["do", "session.select", "session_id=\(F.api)"]])
        #expect(fronted.count == 1)
        #expect(outcome == .dismiss)
    }

    @Test func whenRemoteControlIsOffReturnFailsAndAnInformationalResultSaysHowToTurnItOn() async throws {
        let rex = FakeRexRunner()
        rex.answer(["do", "session.select", "session_id=\(F.lagoon)"], with: F.remoteControlOff)
        let fronted = FrontingRecorder()
        let plugin = RexPlugin(runner: rex, bringRexToFront: { fronted.record() })
        let tab = try #require(await rootResults(plugin, "a").first { $0.id == F.claudeTab })

        let outcome = await plugin.perform(tab, action: try #require(tab.action(for: nil)))
        let results = await rootResults(plugin, "rex")

        #expect(outcome == .failed)
        #expect(fronted.count == 0)
        #expect(!rex.calls.contains { $0.first == "focus" })
        let info = try #require(results.first { $0.isInformational })
        #expect(info.title == "Rex Remote Control is off")
        #expect(info.subtitle == "Turn on Remote Control in Rex Settings under General to jump to sessions and tabs")
        #expect(results.contains { $0.id == F.claudeTab })
    }

    @Test func aSelectFailingForAnotherReasonFailsWithoutSayingRemoteControlIsOff() async throws {
        let rex = FakeRexRunner()
        rex.answer(
            ["do", "session.select", "session_id=\(F.lagoon)"],
            with: RexOutput(stdout: "", stderr: "Error: no app client is connected\n", exitCode: 1)
        )
        let plugin = RexPlugin(runner: rex)
        let tab = try #require(await rootResults(plugin, "a").first { $0.id == F.claudeTab })

        let outcome = await plugin.perform(tab, action: try #require(tab.action(for: nil)))
        let results = await rootResults(plugin, "rex")

        #expect(outcome == .failed)
        #expect(!results.contains { $0.isInformational })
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
