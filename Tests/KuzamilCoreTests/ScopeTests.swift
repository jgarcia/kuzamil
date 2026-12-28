import KuzamilCore
import Testing

@MainActor
struct ScopeTests {
    let files = Command(
        id: "files", name: "Files", icon: .symbol(name: "doc"), placeholder: "Search files…", kind: .entersScope
    )

    /// A Launcher with a Files-like Plugin (answering only in its Scope) and a Root Plugin, summoned.
    func launcher(scopeResults: [Result] = [result("report", "q3-report.pdf"), result("notes", "notes.txt")])
        -> (Launcher, FakePlugin, FakePlugin)
    {
        let scoped = FakePlugin(id: "files", answersAtRoot: false, results: scopeResults, commands: [files])
        let root = FakePlugin(id: "root", results: [result("fig", "Figma"), result("fil", "Filmora")])
        let launcher = Launcher(registry: PluginRegistry([root, scoped]))
        launcher.summon()
        return (launcher, scoped, root)
    }

    /// Waits for the Result (or Command) with `id` to show, then moves the selection to it.
    func select(_ id: String, isCommand: Bool = false, in launcher: Launcher) async throws {
        func matches(_ r: LauncherResult?) -> Bool { r?.result.id == id && (r?.command != nil) == isCommand }
        try await eventually("\(id) shown") { launcher.results.contains { matches($0) } }
        while !matches(launcher.selectedResult) { launcher.handle(.down) }
    }

    /// Types "fi" at the Root and picks the Files Command with `key`.
    func enterFiles(_ launcher: Launcher, with key: Launcher.Key = .enter()) async throws {
        launcher.setQuery("fi")
        try await select("files", isCommand: true, in: launcher)
        launcher.handle(key)
        try await eventually { launcher.breadcrumb == ["Files"] }
    }

    @Test func pickingAnEnterScopeCommandEntersItsScopeWithTheScopesIconPlaceholderAndBreadcrumb() async throws {
        let plugin = FakePlugin(id: "files", answersAtRoot: false, commands: [files])
        let launcher = Launcher(registry: PluginRegistry([plugin]))

        launcher.summon()
        #expect(launcher.fieldIcon == .symbol(name: "magnifyingglass"))
        #expect(launcher.placeholder == "Search")
        #expect(launcher.breadcrumb.isEmpty)
        launcher.setQuery("fil")
        try await eventually { launcher.selectedResult?.command != nil }
        launcher.handle(.enter())
        try await eventually { !launcher.breadcrumb.isEmpty }

        #expect(launcher.breadcrumb == ["Files"])
        #expect(launcher.fieldIcon == .symbol(name: "doc"))
        #expect(launcher.placeholder == "Search files…")
        #expect(launcher.query == "")
        #expect(launcher.isOpen)
    }

    @Test func tabOnAnEnterScopeCommandEntersItsScope() async throws {
        let (launcher, _, _) = launcher()

        try await enterFiles(launcher, with: .tab)

        #expect(launcher.placeholder == "Search files…")
    }

    @Test func tabOnAnyOtherResultDoesNothing() async throws {
        let (launcher, scoped, root) = launcher()
        launcher.setQuery("fi")
        try await select("fig", in: launcher)

        launcher.handle(.tab)
        try await settle()

        #expect(launcher.breadcrumb.isEmpty)
        #expect(launcher.query == "fi")
        #expect(root.performed.isEmpty && scoped.performed.isEmpty)
    }

    @Test func insideAScopeOnlyItsPluginAnswersAndCommandsAreNotShown() async throws {
        let (launcher, scoped, _) = launcher()
        nonisolated(unsafe) var asked: [Query] = []
        scoped.respond { q, c in
            asked.append(q)
            c.yield(ResultBatch([result("report", "q3-report.pdf"), result("file", "Files.md")]))
            c.finish()
        }
        try await enterFiles(launcher)

        launcher.setQuery("rep")
        try await eventually { launcher.results.map(\.result.id) == ["report"] }
        launcher.setQuery("fi")
        try await eventually { launcher.results.map(\.result.id) == ["file"] }

        #expect(asked.last == Query(text: "fi", scope: ScopeTarget(pluginID: "files", commandID: "files")))
        #expect(launcher.results.allSatisfy { $0.pluginID == "files" && $0.command == nil })
    }

    @Test func escapeClearsTheQueryThenBacksOutOfTheScopeThenDismisses() async throws {
        let (launcher, _, _) = launcher()
        try await enterFiles(launcher)
        launcher.setQuery("rep")

        launcher.handle(.escape)
        #expect(launcher.query == "")
        #expect(launcher.breadcrumb == ["Files"])

        launcher.handle(.escape)
        #expect(launcher.breadcrumb.isEmpty)
        #expect(launcher.isOpen)
        #expect(launcher.query == "fi")

        launcher.handle(.escape) // clears the restored Root query
        #expect(launcher.query == "")
        launcher.handle(.escape)
        #expect(!launcher.isOpen)
    }

    @Test func deleteBackwardOnAnEmptyQueryBacksOutButIsLeftToTheFieldOtherwise() async throws {
        let (launcher, _, _) = launcher()
        try await enterFiles(launcher)
        launcher.setQuery("r")

        #expect(launcher.handle(.deleteBackward) == false)
        #expect(launcher.breadcrumb == ["Files"])

        launcher.setQuery("")
        #expect(launcher.handle(.deleteBackward) == true)
        #expect(launcher.breadcrumb.isEmpty)
        #expect(launcher.isOpen)
    }

    @Test func deleteBackwardOnAnEmptyQueryAtTheRootDoesNothing() async throws {
        let (launcher, _, _) = launcher()

        launcher.handle(.deleteBackward)

        #expect(launcher.isOpen)
        #expect(launcher.breadcrumb.isEmpty)
    }

    @Test func backingOutRestoresThePreviousLevelsQueryAndSelection() async throws {
        let (launcher, _, _) = launcher()
        try await enterFiles(launcher, with: .tab)
        launcher.setQuery("txt")
        try await eventually { launcher.results.map(\.result.id) == ["notes"] }

        launcher.handle(.escape)
        launcher.handle(.escape)

        #expect(launcher.query == "fi")
        #expect(launcher.selectedResult?.result.id == "files")
        #expect(launcher.selectedResult?.command != nil)
        try await settle() // the restored query's refreshed Results keep the selection
        #expect(launcher.selectedResult?.result.id == "files")
        #expect(Set(launcher.results.map(\.result.title)) == ["Figma", "Filmora", "Files"])
    }

    @Test func anActionWhoseOutcomeEntersAScopePushesItAndScopesStack() async throws {
        let (launcher, scoped, _) = launcher()
        scoped.outcome = .enterScope(ScopeTarget(pluginID: "files", commandID: "files"))
        try await enterFiles(launcher)
        launcher.setQuery("txt")
        try await select("notes", in: launcher)

        launcher.handle(.enter())

        try await eventually { launcher.breadcrumb == ["Files", "Files"] }
        #expect(launcher.query == "")
        launcher.handle(.escape)
        #expect(launcher.breadcrumb == ["Files"])
        #expect(launcher.query == "txt")
        #expect(launcher.selectedResult?.result.id == "notes")
    }

    @Test func anActionCanEnterACommandsScopeWithParameterValuesLandingOnAnEmptyQueryWithTheParameterInTheBreadcrumb() async throws {
        let runInRex = Command(id: "run", name: "Run in Rex", parameters: ["session"], appearsAtRoot: false, kind: .entersScope)
        let rex = FakePlugin(id: "rex", results: [result("lagoon", "twilight-lagoon")], commands: [runInRex])
        let target = ScopeTarget(
            pluginID: "rex", commandID: "run", parameters: ["session": "session:1"], parameterText: "twilight-lagoon"
        )
        rex.outcome = .enterScope(target)
        nonisolated(unsafe) var asked: [Query] = []
        rex.respond { q, c in
            asked.append(q)
            c.yield(ResultBatch([result("lagoon", "twilight-lagoon")]))
            c.finish()
        }
        let launcher = Launcher(registry: PluginRegistry([rex]))
        launcher.summon()
        launcher.setQuery("twi")
        try await select("lagoon", in: launcher)

        launcher.handle(.enter())

        try await eventually { !launcher.breadcrumb.isEmpty }
        #expect(launcher.breadcrumb == ["Run in Rex · twilight-lagoon"])
        #expect(launcher.query == "")
        try await eventually { asked.last?.scope != nil }
        #expect(asked.last == Query(text: "", scope: target))
        launcher.handle(.escape)
        #expect(launcher.breadcrumb.isEmpty)
        #expect(launcher.query == "twi")
    }

    @Test func dismissingLeavesTheScopeSoTheNextSummonStartsAtTheRoot() async throws {
        let (launcher, _, _) = launcher()
        try await enterFiles(launcher, with: .tab)

        launcher.dismiss()
        launcher.summon()

        #expect(launcher.breadcrumb.isEmpty)
        #expect(launcher.placeholder == "Search")
    }

    // MARK: Pre-ordered batches

    @Test func aPreOrderedBatchKeepsThePluginsOrderInsideAScopeEvenWhenTheQueryWouldRankItOtherwise() async throws {
        let (launcher, scoped, _) = launcher()
        scoped.respond { _, c in
            // Ranked, "rep" would put the exact match first and leave out the non-match.
            c.yield(ResultBatch([result("b", "q3-report.pdf"), result("x", "other"), result("a", "rep")], isPreOrdered: true))
            c.finish()
        }
        try await enterFiles(launcher)

        launcher.setQuery("rep")
        try await eventually { !launcher.results.isEmpty }

        #expect(launcher.results.map(\.result.id) == ["b", "x", "a"])
        #expect(launcher.selectedResult?.result.id == "b")
    }

    @Test func picksDoNotReorderAPreOrderedBatch() async throws {
        let (launcher, scoped, _) = launcher()
        scoped.outcome = .stayOpen
        scoped.respond { _, c in
            c.yield(ResultBatch([result("b", "rep b"), result("a", "rep a")], isPreOrdered: true))
            c.finish()
        }
        try await enterFiles(launcher)

        // Picked for this very query, "a" would rank first if history applied.
        for _ in 0..<3 {
            launcher.setQuery("")
            launcher.setQuery("rep")
            try await select("a", in: launcher)
            launcher.handle(.enter())
            try await eventually { scoped.performed.last?.resultID == "a" }
        }
        launcher.setQuery("")
        launcher.setQuery("rep")
        try await eventually { launcher.results.count == 2 }

        #expect(launcher.results.map(\.result.id) == ["b", "a"])
        #expect(launcher.selectedResult?.result.id == "b")
    }

    @Test func aPreOrderedBatchIsRejectedAtTheRoot() async throws {
        let root = FakePlugin(id: "root")
        root.respond { _, c in
            c.yield(ResultBatch([result("fig", "Figma")], isPreOrdered: true))
            c.finish()
        }
        let other = FakePlugin(id: "other", results: [result("fil", "Filmora")])
        let launcher = Launcher(registry: PluginRegistry([root, other]))
        launcher.summon()

        launcher.setQuery("f")
        try await eventually { !launcher.results.isEmpty }
        try await settle()

        #expect(launcher.results.map(\.result.id) == ["fil"])
    }

    // MARK: Leading Results

    @Test func aLeadingResultShowsFirstInsideAScopeWhateverTheQueryAndIsSelected() async throws {
        let (launcher, scoped, _) = launcher()
        scoped.respond { _, c in
            c.yield(ResultBatch([result("report", "q3-report.pdf"), result("rep", "rep")], leading: [result("allow", "Allow access")]))
            c.finish()
        }
        try await enterFiles(launcher)

        launcher.setQuery("rep")
        try await eventually { launcher.results.count == 3 }

        #expect(launcher.results.map(\.result.id) == ["allow", "rep", "report"])
        #expect(launcher.selectedResult?.result.id == "allow")
    }

    @Test func atTheRootALeadingResultIsRankedWithTheRestAndShowsOnlyWhenTheQueryMatchesIt() async throws {
        let root = FakePlugin(id: "root")
        root.respond { _, c in
            c.yield(ResultBatch([result("fig", "Figma")], leading: [result("allow", "Allow access")]))
            c.finish()
        }
        let launcher = Launcher(registry: PluginRegistry([root]))
        launcher.summon()

        launcher.setQuery("fig")
        try await eventually { !launcher.results.isEmpty }
        try await settle()
        #expect(launcher.results.map(\.result.id) == ["fig"])

        launcher.setQuery("allow")
        try await eventually { launcher.results.map(\.result.id) == ["allow"] }
    }
}
