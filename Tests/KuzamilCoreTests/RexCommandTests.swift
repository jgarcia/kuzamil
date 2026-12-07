import Foundation
import KuzamilCore
import Testing

/// Run in Rex and Ask Claude, through the Plugin protocol with a fake `rex`. In the fixture the Rex app
/// shows twilight-lagoon, whose active tab is the Claude tab, working in ~/Code/kuzamil.
struct RexCommandTests {
    typealias F = RexFixture

    static let home = "/Users/me"
    static let runInRex = ScopeTarget(pluginID: "rex", commandID: "run-in-rex")
    static let askClaude = ScopeTarget(pluginID: "rex", commandID: "ask-claude")

    /// The zsh that runs a typed command, reading ~/.zshrc so aliases and PATH apply.
    static func shell(_ text: String) -> [String] {
        ["--shell=none", "--keep-open", "--json", "--", "/bin/zsh", "-l", "-i", "-c", text]
    }

    static func select(_ session: String) -> [String] {
        ["do", "session.select", "session_id=\(session)"]
    }

    func makePlugin(_ rex: FakeRexRunner, fronted: FrontingRecorder = FrontingRecorder()) -> RexPlugin {
        RexPlugin(runner: rex, homeFolder: Self.home, bringRexToFront: { fronted.record() })
    }

    func results(_ plugin: RexPlugin, _ text: String, in scope: ScopeTarget) async -> [Result] {
        var last: [Result] = []
        for await batch in plugin.results(for: Query(text: text, scope: scope)) { last = batch.results }
        return last
    }

    /// Answers `text` in `scope`, then performs the Action ↩ runs with `modifier` on the only selectable
    /// Result (or the one with `id`). Returns the outcome and the `rex` calls the Action made.
    func pick(
        _ text: String, in scope: ScopeTarget, id: String? = nil, modifier: Modifier? = nil,
        plugin: RexPlugin, rex: FakeRexRunner
    ) async throws -> (Outcome, [[String]]) {
        let shown = await results(plugin, text, in: scope).filter { !$0.isInformational }
        let result = try #require(id.map { id in shown.first { $0.id == id } } ?? shown.first)
        let before = rex.calls.count
        let outcome = await plugin.perform(result, action: try #require(result.action(for: modifier)))
        return (outcome, Array(rex.calls.dropFirst(before)))
    }

    // MARK: Commands

    @Test func declaresRunInRexWithWorkingDirectorySessionAndTabParametersAndAskClaudeBothEnteringScopes() {
        let commands = makePlugin(FakeRexRunner()).commands.filter(\.appearsAtRoot)

        #expect(commands.map(\.name) == ["Run in Rex", "Ask Claude"])
        #expect(commands.map(\.id) == ["run-in-rex", "ask-claude"])
        #expect(commands.allSatisfy { $0.kind == .entersScope })
        #expect(commands[0].parameters == ["cwd", "session", "tab"])
    }

    // MARK: Run in Rex

    @Test func theRunInRexScopeShowsWhatYouTypeAsOneResultWithItsThreeActions() async throws {
        let plugin = makePlugin(FakeRexRunner())

        let shown = await results(plugin, "make test", in: Self.runInRex)

        let run = try #require(shown.first)
        #expect(shown.count == 1)
        #expect(run.title == "Run `make test`")
        #expect(run.action(for: nil)?.label == "Run in New Tab")
        #expect(run.action(for: .command)?.label == "Run in Split")
        #expect(run.action(for: .option)?.label == "Run in Session…")
    }

    @Test func withNothingTypedTheRunInRexScopeIsEmpty() async {
        #expect(await results(makePlugin(FakeRexRunner()), "", in: Self.runInRex).isEmpty)
    }

    @Test func returnRunsInANewTabOfTheCurrentSessionInTheFocusedPanesCwdFocusesItAndDismissesRememberingIt() async throws {
        let rex = FakeRexRunner()
        let run = ["run", "-s", F.lagoon, "-c", "/Users/me/Code/kuzamil"] + Self.shell("make test")
        rex.answer(run, with: F.ok(F.ranInNewTab))
        rex.answer(Self.select(F.lagoon), with: F.ok(""))
        let fronted = FrontingRecorder()

        let (outcome, calls) = try await pick("make test", in: Self.runInRex, plugin: makePlugin(rex, fronted: fronted), rex: rex)

        #expect(calls == [run, Self.select(F.lagoon)])
        #expect(fronted.count == 1)
        #expect(outcome == .dismissRemembering([F.newTab, F.lagoon]))
    }

    @Test func theWorkingDirectoryParameterWinsOverTheFocusedPanesCwd() async throws {
        let rex = FakeRexRunner()
        let run = ["run", "-s", F.lagoon, "-c", "/Users/me/Documents/Work"] + Self.shell("ls")
        rex.answer(run, with: F.ok(F.ranInNewTab))
        let scope = ScopeTarget(pluginID: "rex", commandID: "run-in-rex", parameters: ["cwd": "/Users/me/Documents/Work"])

        let (_, calls) = try await pick("ls", in: scope, plugin: makePlugin(rex), rex: rex)

        #expect(calls.first == run)
    }

    @Test func targetingASessionRunsInANewTabThereInItsActiveTabsFocusedPanesCwd() async throws {
        let rex = FakeRexRunner()
        let run = ["run", "-s", F.api, "-c", "/tmp/api"] + Self.shell("npm test")
        rex.answer(run, with: F.ok(F.ranInNewTab))
        rex.answer(Self.select(F.api), with: F.ok(""))
        let scope = ScopeTarget(pluginID: "rex", commandID: "run-in-rex", parameters: ["session": F.api])

        let (outcome, calls) = try await pick("npm test", in: scope, plugin: makePlugin(rex), rex: rex)

        #expect(calls == [run, Self.select(F.api)])
        #expect(outcome == .dismissRemembering([F.newTab, F.api]))
    }

    @Test func targetingATabRunsInANewTabOfItsSessionInThatTabsFocusedPanesCwd() async throws {
        let rex = FakeRexRunner()
        let run = ["run", "-s", F.lagoon, "-c", "/Users/me"] + Self.shell("ls")
        rex.answer(run, with: F.ok(F.ranInNewTab))
        let scope = ScopeTarget(pluginID: "rex", commandID: "run-in-rex", parameters: ["session": F.lagoon, "tab": F.shellTab])

        let (_, calls) = try await pick("ls", in: scope, plugin: makePlugin(rex), rex: rex)

        #expect(calls.first == run)
    }

    @Test func commandReturnTargetingATabSplitsThatTabsFocusedPane() async throws {
        let rex = FakeRexRunner()
        let split = ["split", "-s", F.lagoon, "-b", F.shellBlock, "--split=right", "-c", "/Users/me"] + Self.shell("ls")
        rex.answer(split, with: F.ok(F.split))
        rex.answer(Self.select(F.lagoon), with: F.ok(""))
        let scope = ScopeTarget(pluginID: "rex", commandID: "run-in-rex", parameters: ["session": F.lagoon, "tab": F.shellTab])

        let (outcome, calls) = try await pick("ls", in: scope, modifier: .command, plugin: makePlugin(rex), rex: rex)

        #expect(calls == [split, Self.select(F.lagoon)])
        #expect(outcome == .dismiss)
    }

    @Test func commandReturnTargetingASessionSplitsItsActiveTabsFocusedPane() async throws {
        let rex = FakeRexRunner()
        let split = ["split", "-s", F.api, "-b", F.apiBlock, "--split=right", "-c", "/tmp/api"] + Self.shell("ls")
        rex.answer(split, with: F.ok(F.split))

        let scope = ScopeTarget(pluginID: "rex", commandID: "run-in-rex", parameters: ["session": F.api])
        let (_, calls) = try await pick("ls", in: scope, modifier: .command, plugin: makePlugin(rex), rex: rex)

        #expect(calls.first == split)
    }

    @Test func withoutAForegroundCwdTheCommandRunsInTheHomeFolder() async throws {
        let rex = FakeRexRunner()
        rex.answer(F.block(F.lagoon, F.claudeBlock, "process"), with: F.ok(F.process(cwd: nil)))
        let run = ["run", "-s", F.lagoon, "-c", Self.home] + Self.shell("ls")
        rex.answer(run, with: F.ok(F.ranInNewTab))

        let (_, calls) = try await pick("ls", in: Self.runInRex, plugin: makePlugin(rex), rex: rex)

        #expect(calls.first == run)
    }

    @Test func withNoSessionShownInTheAppTheFirstSessionIsTheCurrentOne() async throws {
        let rex = FakeRexRunner()
        rex.answer(["ls", "--json"], with: F.ok(#"{"sessions":[{"session_id":"\#(F.api)","label":"api-server"}]}"#))
        let run = ["run", "-s", F.api, "-c", "/tmp/api"] + Self.shell("npm test")
        rex.answer(run, with: F.ok(F.ranInNewTab))

        let (_, calls) = try await pick("npm test", in: Self.runInRex, plugin: makePlugin(rex), rex: rex)

        #expect(calls.first == run)
    }

    @Test func aFailedRunStaysOpen() async throws {
        let rex = FakeRexRunner() // answers the run with exit 1

        let (outcome, calls) = try await pick("make test", in: Self.runInRex, plugin: makePlugin(rex), rex: rex)

        #expect(calls.count == 1)
        #expect(outcome == .stayOpen)
    }

    @Test func commandReturnSplitsTheFocusedPaneToTheRightAndDismisses() async throws {
        let rex = FakeRexRunner()
        let split = ["split", "-s", F.lagoon, "-b", F.claudeBlock, "--split=right", "-c", "/Users/me/Code/kuzamil"]
            + Self.shell("make test")
        rex.answer(split, with: F.ok(F.split))
        rex.answer(Self.select(F.lagoon), with: F.ok(""))
        let fronted = FrontingRecorder()

        let (outcome, calls) = try await pick(
            "make test", in: Self.runInRex, modifier: .command, plugin: makePlugin(rex, fronted: fronted), rex: rex
        )

        #expect(calls == [split, Self.select(F.lagoon)])
        #expect(fronted.count == 1)
        #expect(outcome == .dismiss)
    }

    @Test func optionReturnEntersTheSessionPickerCarryingTheCommandAndWorkingDirectory() async throws {
        let rex = FakeRexRunner()
        let scope = ScopeTarget(pluginID: "rex", commandID: "run-in-rex", parameters: ["cwd": "/Users/me/Documents"])

        let (outcome, calls) = try await pick("make test", in: scope, modifier: .option, plugin: makePlugin(rex), rex: rex)

        #expect(calls.isEmpty)
        #expect(outcome == .enterScope(ScopeTarget(
            pluginID: "rex", commandID: "pick-session", parameters: ["command": "make test", "cwd": "/Users/me/Documents"]
        )))
    }

    @Test func theSessionPickerListsEverySessionAndIsNotAtTheRoot() async throws {
        let plugin = makePlugin(FakeRexRunner())
        let picker = try #require(plugin.commands.first { $0.id == "pick-session" })
        let scope = ScopeTarget(pluginID: "rex", commandID: "pick-session", parameters: ["command": "make test"])

        let shown = await results(plugin, "", in: scope)

        #expect(!picker.appearsAtRoot)
        #expect(shown.map(\.id) == [F.lagoon, F.api])
        #expect(shown.map(\.title) == ["twilight-lagoon", "api-server"])
        #expect(shown.first?.action(for: nil)?.label == "Run Here")
    }

    @Test func pickingASessionRunsInANewTabThereInItsFocusedPanesCwd() async throws {
        let rex = FakeRexRunner()
        let run = ["run", "-s", F.api, "-c", "/tmp/api"] + Self.shell("make test")
        rex.answer(run, with: F.ok(F.ranInNewTab))
        rex.answer(Self.select(F.api), with: F.ok(""))
        let scope = ScopeTarget(pluginID: "rex", commandID: "pick-session", parameters: ["command": "make test"])
        let fronted = FrontingRecorder()

        let (outcome, calls) = try await pick("", in: scope, id: F.api, plugin: makePlugin(rex, fronted: fronted), rex: rex)

        #expect(calls == [run, Self.select(F.api)])
        #expect(fronted.count == 1)
        #expect(outcome == .dismissRemembering([F.newTab, F.api]))
    }

    @Test func pickingASessionKeepsTheWorkingDirectoryParameter() async throws {
        let rex = FakeRexRunner()
        let run = ["run", "-s", F.api, "-c", "/Users/me/Documents"] + Self.shell("make test")
        rex.answer(run, with: F.ok(F.ranInNewTab))
        let scope = ScopeTarget(
            pluginID: "rex", commandID: "pick-session", parameters: ["command": "make test", "cwd": "/Users/me/Documents"]
        )

        let (_, calls) = try await pick("", in: scope, id: F.api, plugin: makePlugin(rex), rex: rex)

        #expect(calls.first == run)
    }

    @Test func whenRexIsNotFoundTheRunInRexScopeSaysSo() async throws {
        let shown = await results(makePlugin(FakeRexRunner(installed: false)), "make test", in: Self.runInRex)

        #expect(shown.first?.isInformational == true)
        #expect(shown.first?.title == "Rex not found")
    }

    // MARK: Ask Claude

    @Test func theAskClaudeScopeShowsThePromptAsOneResult() async throws {
        let shown = await results(makePlugin(FakeRexRunner()), "why do the tests fail?", in: Self.askClaude)

        #expect(shown.map(\.title) == ["Ask Claude “why do the tests fail?”"])
        #expect(shown.first?.action(for: nil)?.label == "Ask in New Tab")
        #expect(await results(makePlugin(FakeRexRunner()), "", in: Self.askClaude).isEmpty)
    }

    @Test func returnRunsClaudeWithThePromptInANewTabFocusesItAndDismissesRememberingIt() async throws {
        let rex = FakeRexRunner()
        let run = ["run", "-s", F.lagoon, "-c", "/Users/me/Code/kuzamil", "--interactive", "--json", "--",
                   "claude", "why don't the 'tests' pass?"]
        rex.answer(run, with: F.ok(F.ranInNewTab))
        rex.answer(Self.select(F.lagoon), with: F.ok(""))
        let fronted = FrontingRecorder()

        let (outcome, calls) = try await pick(
            "why don't the 'tests' pass?", in: Self.askClaude, plugin: makePlugin(rex, fronted: fronted), rex: rex
        )

        #expect(calls == [run, Self.select(F.lagoon)])
        #expect(fronted.count == 1)
        #expect(outcome == .dismissRemembering([F.newTab, F.lagoon]))
    }

    // MARK: At the Root

    @Test @MainActor func whenRexIsNotFoundTheRootShowsItBelowRunInRex() async throws {
        let launcher = Launcher(registry: PluginRegistry([makePlugin(FakeRexRunner(installed: false))]))

        launcher.summon()
        launcher.setQuery("run")
        try await eventually { launcher.results.count == 2 }

        #expect(launcher.results.map(\.result.title) == ["Run in Rex", "Rex not found"])
    }

    @Test @MainActor func runningANewTabRemembersItSoItRanksAtTheRootByItsTabId() async throws {
        let rex = FakeRexRunner()
        rex.answer(["run", "-s", F.lagoon, "-c", "/Users/me/Code/kuzamil"] + Self.shell("make test"), with: F.ok(F.ranInNewTab))
        let launcher = Launcher(registry: PluginRegistry([makePlugin(rex)]), history: PickHistory())
        launcher.summon()
        launcher.setQuery("run in")
        try await eventually("Run in Rex selected") { launcher.selectedResult?.command?.id == "run-in-rex" }
        launcher.handle(.tab)
        launcher.setQuery("make test")
        try await eventually { !launcher.results.isEmpty }
        launcher.handle(.enter())
        try await eventually("dismissed") { !launcher.isOpen }
        try await settle() // lets the dismissed hook mark the snapshot stale

        // The next summon sees the new tab, and it outranks its session's other tabs.
        rex.answer(["session", "inspect", F.lagoon, "--json"], with: F.ok(F.inspect(F.lagoon, "twilight-lagoon", active: F.newTab, windows: [
            (F.shellTab, "Window 922ba9ab", F.shellBlock),
            (F.claudeTab, "Window d0ef4d49", F.claudeBlock),
            (F.newTab, "Window ffffff04", F.newBlock), // alphabetically after the shell tab,
        ])))
        launcher.summon()
        launcher.setQuery("window")
        try await eventually("every tab") { launcher.results.count == 4 }
        try await settle()

        #expect(launcher.results.first?.result.id == F.newTab)
    }
}
