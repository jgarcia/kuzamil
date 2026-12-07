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
}
