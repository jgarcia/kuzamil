import Foundation
import KuzamilCore
import Testing

/// Sessions and tabs of the Hosts `rex hosts` lists, alongside the local ones.
struct RexHostTests {
    typealias F = RexFixture
    typealias H = RexHostFixture

    func makePlugin(_ rex: FakeRexRunner, fronted: FrontingRecorder = FrontingRecorder()) -> RexPlugin {
        RexPlugin(runner: rex, homeFolder: "/Users/me", bringRexToFront: { fronted.record() })
    }

    func batches(_ plugin: RexPlugin, _ text: String = "a", in scope: ScopeTarget? = nil) async -> [[Result]] {
        var batches: [[Result]] = []
        for await batch in plugin.results(for: Query(text: text, scope: scope)) { batches.append(batch.results) }
        return batches
    }

    func results(_ plugin: RexPlugin, _ text: String = "a", in scope: ScopeTarget? = nil) async -> [Result] {
        await batches(plugin, text, in: scope).last ?? []
    }

    @Test func aHostsSessionsAndTabsJoinTheRootAfterTheLocalOnesNamingTheHost() async throws {
        let results = await results(makePlugin(FakeRexRunner(H.snapshot)))

        #expect(results.map(\.id) == [F.lagoon, F.shellTab, F.claudeTab, F.api, F.apiTab, H.hollow, H.hollowTab])
        let session = try #require(results.first { $0.id == H.hollow })
        #expect(session.title == "shy-hollow")
        #expect(session.subtitle == "gallifrey · Rex session · 1 tab")
        #expect(session.extraMatchFields == ["gallifrey"])
        let tab = try #require(results.first { $0.id == H.hollowTab })
        #expect(tab.title == "cargo watch")
        #expect(tab.subtitle == "gallifrey · shy-hollow · ~/Code/rex")
        #expect(tab.extraMatchFields == ["gallifrey", "shy-hollow", "Window 7a461781"])
        #expect(tab.badge == StateBadge(label: "blocked", tone: .blocked))
    }

    @Test func theLocalSessionsAndTabsComeAtOnceAndTheHostsJoinInALaterBatch() async {
        let batches = await batches(makePlugin(FakeRexRunner(H.snapshot)))

        #expect(batches.map { $0.map(\.id) } == [
            [F.lagoon, F.shellTab, F.claudeTab, F.api, F.apiTab],
            [F.lagoon, F.shellTab, F.claudeTab, F.api, F.apiTab, H.hollow, H.hollowTab],
        ])
    }

    @Test func aHostThatDoesNotAnswerInTimeIsLeftOut() async {
        let rex = FakeRexRunner(H.snapshot)
        rex.hang(H.on(["ls"]))
        let plugin = RexPlugin(runner: rex, hostTimeout: .milliseconds(50))

        let clock = ContinuousClock()
        let started = clock.now
        let batches = await batches(plugin)

        #expect(batches.map { $0.map(\.id) } == [[F.lagoon, F.shellTab, F.claudeTab, F.api, F.apiTab]])
        #expect(clock.now - started < .seconds(5))
    }

    @Test func aHostThatFailsIsLeftOut() async {
        let rex = FakeRexRunner(H.snapshot)
        rex.answer(H.on(["ls", "--json"]), with: RexOutput(stdout: "", stderr: "Error: no route to host", exitCode: 1))

        let results = await results(makePlugin(rex))

        #expect(results.map(\.id) == [F.lagoon, F.shellTab, F.claudeTab, F.api, F.apiTab])
    }

    // MARK: Jumping to a Host's session

    /// Performs the Action `modifier` picks on the Result `id`, returning the outcome and the calls it made.
    func perform(
        _ id: String, modifier: Modifier? = nil, text: String = "a", in scope: ScopeTarget? = nil,
        plugin: RexPlugin, rex: FakeRexRunner
    ) async throws -> (Outcome, [[String]]) {
        let result = try #require(await results(plugin, text, in: scope).first { $0.id == id })
        let before = rex.calls.count
        let outcome = await plugin.perform(result, action: try #require(result.action(for: modifier)))
        return (outcome, Array(rex.calls.dropFirst(before)))
    }

    /// gallifrey's snapshot, with this Mac's app connected to it and accepting the jump.
    static var connected: [[String]: RexOutput] {
        H.snapshot.merging([
            ["client", "ls", "--json"]: H.localClients,
            H.on(["client", "ls", "--json"]): H.hostClients,
            H.select(H.hollow): F.ok(""),
            H.on(["focus", "-s", H.hollow, H.hollowTab]): F.ok(""),
        ]) { $1 }
    }

    @Test func pickingAHostsTabSelectsItsSessionThroughThisMacsAppOnTheHostFocusesTheTabAndDismisses() async throws {
        let rex = FakeRexRunner(Self.connected)
        let fronted = FrontingRecorder()

        let (outcome, calls) = try await perform(H.hollowTab, plugin: makePlugin(rex, fronted: fronted), rex: rex)

        #expect(calls == [
            ["client", "ls", "--json"],
            H.on(["client", "ls", "--json"]),
            H.select(H.hollow),
            H.on(["focus", "-s", H.hollow, H.hollowTab]),
        ])
        #expect(fronted.count == 1)
        #expect(outcome == .dismiss)
    }

    @Test func whenThisMacsAppIsNotConnectedToTheHostPickingConnectsItFirst() async throws {
        let rex = FakeRexRunner(Self.connected)
        let connect = ["do", "client.host.connect", "host=gallifrey"]
        rex.answer(H.on(["client", "ls", "--json"]), with: H.clients(H.app("client:01a25f5a-deee-76ce-8fc1-318f8461c7ba", "Mac mini")))
        rex.answer(connect, with: F.ok(""))
        rex.answer(H.on(["client", "ls", "--json"]), with: H.hostClients, after: connect)

        let (outcome, calls) = try await perform(H.hollowTab, plugin: makePlugin(rex), rex: rex)

        #expect(calls == [
            ["client", "ls", "--json"],
            H.on(["client", "ls", "--json"]),
            connect,
            H.on(["client", "ls", "--json"]),
            H.select(H.hollow),
            H.on(["focus", "-s", H.hollow, H.hollowTab]),
        ])
        #expect(outcome == .dismiss)
    }

    @Test func whenTheAppRefusesBecauseRemoteControlIsOffPickingAHostsTabFailsAndTheRootSaysHowToTurnItOn() async throws {
        let rex = FakeRexRunner(Self.connected)
        rex.answer(H.select(H.hollow), with: F.remoteControlOff)
        let plugin = makePlugin(rex)

        let (outcome, _) = try await perform(H.hollowTab, plugin: plugin, rex: rex)

        #expect(outcome == .failed)
        #expect(await results(plugin).first?.id == "remote-control-off")
    }

    @Test func whenTheAppRefusesToConnectToTheHostBecauseRemoteControlIsOffPickingFailsAndTheRootSaysHowToTurnItOn() async throws {
        let rex = FakeRexRunner(Self.connected)
        rex.answer(H.on(["client", "ls", "--json"]), with: H.clients(H.cli))
        rex.answer(["do", "client.host.connect", "host=gallifrey"], with: F.remoteControlOff)
        let plugin = makePlugin(rex)

        let (outcome, _) = try await perform(H.hollowTab, plugin: plugin, rex: rex)

        #expect(outcome == .failed)
        #expect(await results(plugin).first?.id == "remote-control-off")
    }

    // MARK: The tabs and panes Scopes of a Host's session

    @Test func aHostsSessionShowsItsTabsNamingTheHost() async throws {
        let rex = FakeRexRunner(Self.connected)
        let plugin = makePlugin(rex)

        let (outcome, _) = try await perform(H.hollow, modifier: .command, plugin: plugin, rex: rex)
        guard case .enterScope(let tabs) = outcome else { Issue.record("no Scope entered"); return }
        let shown = await results(plugin, "", in: tabs)

        #expect(shown.map(\.id) == [H.hollowTab])
        #expect(shown.first?.subtitle == "gallifrey · shy-hollow · ~/Code/rex")
    }

    @Test func aHostsTabShowsItsPanesFromTheHostNamingTheHostAndPickingOneFocusesItThere() async throws {
        let rex = FakeRexRunner(Self.connected)
        rex.answer(H.on(["focus", "-s", H.hollow, H.hollowBlock]), with: F.ok(""))
        let plugin = makePlugin(rex)

        let (outcome, _) = try await perform(H.hollowTab, modifier: .command, plugin: plugin, rex: rex)
        guard case .enterScope(let panes) = outcome else { Issue.record("no Scope entered"); return }
        let shown = await results(plugin, "", in: panes)

        #expect(shown.map(\.id) == [H.hollowBlock])
        #expect(shown.first?.title == "cargo watch")
        #expect(shown.first?.subtitle == "gallifrey · ~/Code/rex")

        let (picked, calls) = try await perform(H.hollowBlock, text: "", in: panes, plugin: plugin, rex: rex)
        #expect(calls.suffix(2) == [H.select(H.hollow), H.on(["focus", "-s", H.hollow, H.hollowBlock])])
        #expect(picked == .dismiss)
    }

    // MARK: Running stays local

    @Test func aHostsSessionsAndTabsHaveNoRunInRexAction() async throws {
        let results = await results(makePlugin(FakeRexRunner(H.snapshot)))

        for id in [H.hollow, H.hollowTab] {
            let result = try #require(results.first { $0.id == id })
            #expect(result.action(for: .option) == nil)
            #expect(result.action(for: .command) != nil)
        }
    }

    @Test func theSessionPickerListsOnlyLocalSessions() async {
        let plugin = makePlugin(FakeRexRunner(H.snapshot))
        _ = await results(plugin) // the Hosts have answered

        let picker = ScopeTarget(pluginID: "rex", commandID: "pick-session", parameters: ["command": "make"])
        let shown = await results(plugin, "", in: picker)

        #expect(shown.map(\.id) == [F.lagoon, F.api])
    }
}
