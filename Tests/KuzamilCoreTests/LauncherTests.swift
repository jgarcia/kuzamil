import KuzamilCore
import Testing

@MainActor
struct LauncherTests {
    @Test func typingShowsMatchingResultsFromARootPlugin() async throws {
        let plugin = FakePlugin(results: [result("safari", "Safari"), result("notes", "Notes"), result("music", "Music")])
        let launcher = Launcher(registry: PluginRegistry([plugin]))

        launcher.summon()
        launcher.setQuery("s")

        try await eventually { !launcher.results.isEmpty }
        #expect(launcher.results.map(\.result.title) == ["Safari", "Music", "Notes"])
    }

    @Test func resultsMatchTheQueryAsACaseInsensitiveSubstringOfTheTitleOrAnExtraField() async throws {
        let tab = Result(id: "tab", title: "zsh", extraMatchFields: ["sandbox session"], actions: .informational)
        let plugin = FakePlugin(results: [result("safari", "Safari"), result("calendar", "Calendar"), result("notes", "Notes"), tab])
        let launcher = Launcher(registry: PluginRegistry([plugin]))

        launcher.summon()
        launcher.setQuery("SA")

        try await eventually { !launcher.results.isEmpty }
        #expect(launcher.results.map(\.result.id) == ["safari", "tab"])
    }

    @Test func anEmptyQueryAtTheRootShowsNoResults() async throws {
        let plugin = FakePlugin(results: [result("safari", "Safari")])
        let launcher = Launcher(registry: PluginRegistry([plugin]))

        launcher.summon()
        launcher.setQuery("s")
        try await eventually { !launcher.results.isEmpty }
        launcher.setQuery("")
        try await settle()

        #expect(launcher.results.isEmpty)
    }

    @Test func aLaterBatchReplacesThatPluginsEarlierBatchAndKeepsOtherPluginsResults() async throws {
        let slow = FakePlugin(id: "slow")
        let fast = FakePlugin(id: "fast", results: [result("fast-a", "a fast")])
        nonisolated(unsafe) var continuation: AsyncStream<ResultBatch>.Continuation?
        slow.respond { _, c in continuation = c }
        let launcher = Launcher(registry: PluginRegistry([slow, fast]))

        launcher.summon()
        launcher.setQuery("a")
        try await eventually { continuation != nil && launcher.results.count == 1 }
        continuation?.yield(ResultBatch([result("slow-1", "a one")]))
        try await eventually { launcher.results.count == 2 }
        continuation?.yield(ResultBatch([result("slow-2", "a two"), result("slow-3", "a three")]))
        try await eventually { launcher.results.count == 3 }

        #expect(Set(launcher.results.map(\.result.id)) == ["slow-2", "slow-3", "fast-a"])
    }

    @Test func typingAgainCancelsThePreviousQuerysStreamAndIgnoresItsLateBatches() async throws {
        let plugin = FakePlugin()
        nonisolated(unsafe) var continuations: [String: AsyncStream<ResultBatch>.Continuation] = [:]
        plugin.respond { q, c in continuations[q.text] = c }
        let launcher = Launcher(registry: PluginRegistry([plugin]))

        launcher.summon()
        launcher.setQuery("a")
        try await eventually { continuations["a"] != nil }
        launcher.setQuery("ab")
        try await eventually { continuations["ab"] != nil }
        continuations["a"]?.yield(ResultBatch([result("stale", "abc stale")]))
        continuations["ab"]?.yield(ResultBatch([result("fresh", "abc fresh")]))
        try await eventually { !launcher.results.isEmpty }
        try await settle()

        #expect(plugin.terminatedQueries.contains("a"))
        #expect(launcher.results.map(\.result.id) == ["fresh"])
    }

    // MARK: Streaming

    @Test func aSlowerPluginsResultsStreamInAfterAFasterPluginsAndAreMergedIntoOneList() async throws {
        let slow = FakePlugin(id: "slow")
        slow.streams([(after: .milliseconds(150), results: [result("slow", "a slow")])])
        let fast = FakePlugin(id: "fast")
        fast.streams([(after: .milliseconds(10), results: [result("fast", "a fast")])])
        let launcher = Launcher(registry: PluginRegistry([slow, fast]))

        launcher.summon()
        launcher.setQuery("a")
        try await eventually { !launcher.results.isEmpty }
        let first = launcher.results.map(\.result.id)
        try await eventually { launcher.results.count == 2 }

        #expect(first == ["fast"])
        #expect(Set(launcher.results.map(\.result.id)) == ["slow", "fast"])
    }

    @Test func eachBatchOfAMultiBatchStreamReplacesThePluginsEarlierBatch() async throws {
        let plugin = FakePlugin()
        plugin.streams([
            (after: .milliseconds(10), results: [result("one", "a one")]),
            (after: .milliseconds(50), results: [result("two", "a two"), result("three", "a three")]),
        ])
        let launcher = Launcher(registry: PluginRegistry([plugin]))

        launcher.summon()
        launcher.setQuery("a")
        try await eventually { launcher.results.map(\.result.id) == ["one"] }
        try await eventually { launcher.results.count == 2 }

        #expect(launcher.results.map(\.result.id) == ["two", "three"])
    }

    @Test func aNeverFinishingStreamIsCancelledByTheNextKeystrokeAndItsLateBatchesNeverShow() async throws {
        let plugin = FakePlugin()
        plugin.streams([(after: .milliseconds(100), results: [result("late", "ab late")])], finishes: false)
        let launcher = Launcher(registry: PluginRegistry([plugin]))

        launcher.summon()
        launcher.setQuery("a")
        try await settle()
        plugin.streams([(after: .milliseconds(10), results: [result("fresh", "ab fresh")])], finishes: false)
        launcher.setQuery("ab")
        try await eventually { plugin.terminatedQueries.contains("a") }
        try await Task.sleep(for: .milliseconds(200))

        #expect(launcher.results.map(\.result.id) == ["fresh"])
        #expect(!plugin.terminatedQueries.contains("ab"))
    }

    @Test func dismissingCancelsANeverFinishingStream() async throws {
        let plugin = FakePlugin()
        plugin.streams([(after: .milliseconds(10), results: [result("one", "a one")])], finishes: false)
        let launcher = Launcher(registry: PluginRegistry([plugin]))

        launcher.summon()
        launcher.setQuery("a")
        try await eventually { !launcher.results.isEmpty }
        launcher.dismiss()

        try await eventually("stream terminated") { plugin.terminatedQueries == ["a"] }
    }

    @Test func eachResultIsLabelledWithThePluginThatContributedIt() async throws {
        let apps = FakePlugin(id: "apps", results: [result("safari", "Safari")])
        let rex = FakePlugin(id: "rex", results: [result("tab", "sandbox")])
        let launcher = Launcher(registry: PluginRegistry([apps, rex]))
        launcher.summon()
        launcher.setQuery("sa")
        try await eventually { launcher.results.count == 2 }

        let labels = Dictionary(uniqueKeysWithValues: launcher.results.map { ($0.result.id, launcher.pluginName(of: $0)) })

        #expect(labels == ["safari": "Apps", "tab": "Rex"])
    }

    // MARK: Selection

    @Test func aNewQuerySelectsTheTopResult() async throws {
        let plugin = FakePlugin(results: [result("one", "a one"), result("two", "a two")])
        let launcher = Launcher(registry: PluginRegistry([plugin]))

        launcher.summon()
        launcher.setQuery("a")
        try await eventually { !launcher.results.isEmpty }

        #expect(launcher.selectedResult?.result.id == "one")
    }

    @Test func downAndUpMoveTheSelectionWrappingAndSkippingInformationalResults() async throws {
        let plugin = FakePlugin(results: [result("one", "a one"), informational("info", "a note"), result("two", "a two")])
        let launcher = Launcher(registry: PluginRegistry([plugin]))
        launcher.summon()
        launcher.setQuery("a")
        try await eventually { !launcher.results.isEmpty }

        var seen: [String?] = []
        for key in [Launcher.Key.down, .down, .up, .up] {
            launcher.handle(key)
            seen.append(launcher.selectedResult?.result.id)
        }

        #expect(seen == ["two", "one", "two", "one"])
    }

    @Test func aLaterBatchKeepsAResultTheUserMovedTo() async throws {
        let plugin = FakePlugin()
        nonisolated(unsafe) var continuation: AsyncStream<ResultBatch>.Continuation?
        plugin.respond { _, c in continuation = c }
        let launcher = Launcher(registry: PluginRegistry([plugin]))
        launcher.summon()
        launcher.setQuery("a")
        try await eventually { continuation != nil }
        continuation?.yield(ResultBatch([result("one", "a one"), result("two", "a two")]))
        try await eventually { launcher.results.count == 2 }

        launcher.handle(.down)
        continuation?.yield(ResultBatch([result("new", "a new"), result("one", "a one"), result("two", "a two")]))
        try await eventually { launcher.results.count == 3 }

        #expect(launcher.selectedResult?.result.id == "two")
    }

    @Test func aLaterBatchMovesAnUntouchedSelectionToTheNewTopResult() async throws {
        let plugin = FakePlugin()
        nonisolated(unsafe) var continuation: AsyncStream<ResultBatch>.Continuation?
        plugin.respond { _, c in continuation = c }
        let launcher = Launcher(registry: PluginRegistry([plugin]))
        launcher.summon()
        launcher.setQuery("a")
        try await eventually { continuation != nil }
        continuation?.yield(ResultBatch([result("one", "a one")]))
        try await eventually { launcher.results.count == 1 }

        continuation?.yield(ResultBatch([result("new", "a new"), result("one", "a one")]))
        try await eventually { launcher.results.count == 2 }

        #expect(launcher.selectedResult?.result.id == "new")
    }

    @Test func aLaterBatchFromAnotherPluginKeepsAResultTheUserMovedTo() async throws {
        let slow = FakePlugin(id: "slow")
        slow.streams([(after: .milliseconds(150), results: [result("slow", "a slow")])])
        let fast = FakePlugin(id: "fast", results: [result("one", "a one"), result("two", "a two")])
        let launcher = Launcher(registry: PluginRegistry([slow, fast]))
        launcher.summon()
        launcher.setQuery("a")
        try await eventually { launcher.results.count == 2 }

        launcher.handle(.down)
        try await eventually { launcher.results.count == 3 }

        #expect(launcher.selectedResult?.result.id == "two")
    }

    @Test func whenTheResultTheUserMovedToIsGoneTheSelectionFollowsTheTop() async throws {
        let plugin = FakePlugin()
        plugin.streams([
            (after: .milliseconds(10), results: [result("one", "a one"), result("two", "a two")]),
            (after: .milliseconds(100), results: [result("new", "a new"), result("one", "a one")]),
            // "new" is still here, but the user never moved to it, so the selection follows the top
            // ("newer" ranks first: its title is an exact match).
            (after: .milliseconds(100), results: [result("newer", "a"), result("new", "a new"), result("one", "a one")]),
        ])
        let launcher = Launcher(registry: PluginRegistry([plugin]))
        launcher.summon()
        launcher.setQuery("a")
        try await eventually { launcher.results.count == 2 }

        launcher.handle(.down)
        try await eventually { launcher.results.first?.result.id == "new" }
        let afterTwoWentAway = launcher.selectedResult?.result.id
        try await eventually { launcher.results.first?.result.id == "newer" }

        #expect(afterTwoWentAway == "new")
        #expect(launcher.selectedResult?.result.id == "newer")
    }

    @Test func aNewQuerySelectsTheTopResultEvenAfterTheUserMoved() async throws {
        let plugin = FakePlugin(results: [result("one", "ab one"), result("two", "ab two")])
        let launcher = Launcher(registry: PluginRegistry([plugin]))
        launcher.summon()
        launcher.setQuery("a")
        try await eventually { launcher.results.count == 2 }
        launcher.handle(.down)

        launcher.setQuery("ab")
        try await eventually { launcher.results.count == 2 }

        #expect(launcher.selectedResult?.result.id == "one")
    }

    // MARK: Actions

    @Test func returnRunsTheSelectedResultsPrimaryActionAndDismissesWhenThePluginSaysSo() async throws {
        let plugin = FakePlugin(results: [result("one", "a one"), result("two", "a two")])
        plugin.outcome = .dismiss
        let launcher = Launcher(registry: PluginRegistry([plugin]))
        launcher.summon()
        launcher.setQuery("a")
        try await eventually { !launcher.results.isEmpty }

        launcher.handle(.down)
        launcher.handle(.enter())
        try await eventually { !launcher.isOpen }

        #expect(plugin.performed.map(\.resultID) == ["two"])
        #expect(plugin.performed.map(\.actionID) == ["open"])
        #expect(plugin.events == ["summoned", "dismissed"])
    }

    @Test func clickingARowRunsItsPrimaryActionAndSelectsIt() async throws {
        let reveal = Action(id: "reveal", label: "Reveal in Finder")
        let plugin = FakePlugin(results: [result("one", "a one"), result("two", "a two", secondary: [.command: reveal])])
        plugin.outcome = .stayOpen
        let launcher = Launcher(registry: PluginRegistry([plugin]))
        launcher.summon()
        launcher.setQuery("a")
        try await eventually { launcher.results.count == 2 }

        launcher.click(launcher.results[1].id)
        try await eventually { !plugin.performed.isEmpty }

        #expect(plugin.performed.map(\.resultID) == ["two"])
        #expect(plugin.performed.map(\.actionID) == ["open"])
        #expect(launcher.selectedResult?.result.id == "two")
    }

    @Test func clickingAnInformationalRowDoesNothing() async throws {
        let plugin = FakePlugin(results: [result("one", "a one"), informational("info", "a note")])
        let launcher = Launcher(registry: PluginRegistry([plugin]))
        launcher.summon()
        launcher.setQuery("a")
        try await eventually { launcher.results.count == 2 }

        launcher.click(launcher.results[1].id)
        try await settle()

        #expect(plugin.performed.isEmpty)
        #expect(launcher.selectedResult?.result.id == "one")
        #expect(launcher.isOpen)
    }

    @Test func aSlowActionFromAnEarlierSummonDoesNotDismissTheLauncherSummonedSince() async throws {
        let plugin = FakePlugin(results: [result("one", "a one")])
        plugin.outcome = .dismiss
        plugin.performDelay = .milliseconds(100)
        let launcher = Launcher(registry: PluginRegistry([plugin]))
        launcher.summon()
        launcher.setQuery("a")
        try await eventually { !launcher.results.isEmpty }

        launcher.handle(.enter())
        try await eventually { !plugin.performed.isEmpty }
        launcher.dismiss()
        launcher.summon()
        try await Task.sleep(for: .milliseconds(200))

        #expect(launcher.isOpen)
    }

    @Test func theLauncherStaysOpenWhenThePluginSaysSo() async throws {
        let plugin = FakePlugin(results: [result("one", "a one")])
        plugin.outcome = .stayOpen
        let launcher = Launcher(registry: PluginRegistry([plugin]))
        launcher.summon()
        launcher.setQuery("a")
        try await eventually { !launcher.results.isEmpty }

        launcher.handle(.enter())
        try await eventually { !plugin.performed.isEmpty }
        try await settle()

        #expect(launcher.isOpen)
    }

    @Test func modifierReturnRunsThatModifiersSecondaryActionAndNothingWhenThereIsNone() async throws {
        let reveal = Action(id: "reveal", label: "Reveal in Finder")
        let plugin = FakePlugin(results: [result("one", "a one", secondary: [.command: reveal])])
        plugin.outcome = .stayOpen
        let launcher = Launcher(registry: PluginRegistry([plugin]))
        launcher.summon()
        launcher.setQuery("a")
        try await eventually { !launcher.results.isEmpty }

        launcher.handle(.enter(.option))
        launcher.handle(.enter(.command))
        try await eventually { !plugin.performed.isEmpty }
        try await settle()

        #expect(plugin.performed.map(\.actionID) == ["reveal"])
    }

    @Test func returnWithNothingSelectedDoesNothing() async throws {
        let plugin = FakePlugin(results: [informational("info", "a note")])
        let launcher = Launcher(registry: PluginRegistry([plugin]))
        launcher.summon()
        launcher.setQuery("a")
        try await eventually { !launcher.results.isEmpty }

        launcher.handle(.enter())
        try await settle()

        #expect(plugin.performed.isEmpty)
        #expect(launcher.isOpen)
    }

    // MARK: Summoning and dismissing

    @Test func escapeOnAnEmptyQueryAtTheRootDismisses() async throws {
        let plugin = FakePlugin()
        let launcher = Launcher(registry: PluginRegistry([plugin]))
        launcher.summon()

        launcher.handle(.escape)

        #expect(!launcher.isOpen)
        try await eventually { plugin.events == ["summoned", "dismissed"] }
    }

    @Test func toggleSummonsWhenClosedAndDismissesWhenOpen() async throws {
        let launcher = Launcher(registry: PluginRegistry([FakePlugin()]))

        launcher.toggle()
        let openedFirst = launcher.isOpen
        launcher.toggle()

        #expect(openedFirst)
        #expect(!launcher.isOpen)
    }

    @Test func summoningAgainStartsWithAnEmptyQueryAndNoResults() async throws {
        let launcher = Launcher(registry: PluginRegistry([FakePlugin(results: [result("one", "a one")])]))
        launcher.summon()
        launcher.setQuery("a")
        try await eventually { !launcher.results.isEmpty }

        launcher.dismiss()
        launcher.summon()

        #expect(launcher.query == "")
        #expect(launcher.results.isEmpty)
    }

    @Test func aTurnedOffPluginGetsNoHooksAndNoQueries() async throws {
        let on = FakePlugin(id: "on", results: [result("on", "a on")])
        let off = FakePlugin(id: "off", results: [result("off", "a off")])
        let launcher = Launcher(registry: PluginRegistry([on, off], isTurnedOn: { $0 != "off" }))

        launcher.summon()
        launcher.setQuery("a")
        try await eventually { !launcher.results.isEmpty }
        try await settle()
        let shown = launcher.results.map(\.result.id)
        launcher.dismiss()
        try await eventually { on.events == ["summoned", "dismissed"] }

        #expect(shown == ["on"])
        #expect(off.events.isEmpty)
        #expect(off.terminatedQueries.isEmpty)
    }
}
