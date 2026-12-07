import KuzamilCore
import Testing

/// Informational Results explain a Plugin's problem: never selectable, never learned from, shown
/// first inside a Scope and only below their Plugin's matching Command at the Root.
@MainActor
struct InformationalResultTests {
    let files = Command(id: "files", name: "Files", placeholder: "Search files…", kind: .entersScope)

    /// Picks the Files Command from the Root, entering its Scope.
    func enterFiles(_ launcher: Launcher) async throws {
        launcher.setQuery("files")
        try await eventually { launcher.selectedResult?.command == files }
        launcher.handle(.enter())
        try await eventually { launcher.breadcrumb == ["Files"] }
    }

    @Test func insideAScopeInformationalResultsAlwaysShowFirstWhateverTheQuery() async throws {
        let plugin = FakePlugin(id: "files", answersAtRoot: false, results: [
            result("report", "q3-report.pdf"),
            informational("indexing", "Spotlight is still indexing"),
            result("rep", "rep"),
        ], commands: [files])
        let launcher = Launcher(registry: PluginRegistry([plugin]))
        launcher.summon()
        try await enterFiles(launcher)

        launcher.setQuery("rep")
        try await eventually { !launcher.results.isEmpty }

        #expect(launcher.results.map(\.result.id) == ["indexing", "rep", "report"])
        #expect(launcher.selectedResult?.result.id == "rep")
    }

    @Test func aFailedActionBeepsKeepsTheSelectionAndShowsTheProblemItTurnedUpAtOnce() async throws {
        let (launcher, plugin) = try await launcherInScope([result("one", "a one"), result("two", "a two")], outcome: .failed)
        launcher.handle(.down)
        let problem = informational("off", "Remote Control is off")
        plugin.respond { _, c in
            c.yield(ResultBatch([result("one", "a one"), result("two", "a two"), problem]))
            c.finish()
        }

        launcher.handle(.enter())
        try await eventually("problem shown") { launcher.results.first?.result.id == "off" }

        #expect(launcher.beeps == 1)
        #expect(launcher.isOpen)
        #expect(launcher.query == "a")
        #expect(launcher.results.count == 3)
        #expect(launcher.selectedResult?.result.id == "two")
    }

    @Test func insideAScopeInformationalResultsShowFirstInAPreOrderedBatchToo() async throws {
        let plugin = FakePlugin(id: "files", answersAtRoot: false, commands: [files])
        plugin.respond { _, c in
            c.yield(ResultBatch([result("b", "b"), informational("off", "Spotlight is off"), result("a", "a")], isPreOrdered: true))
            c.finish()
        }
        let launcher = Launcher(registry: PluginRegistry([plugin]))
        launcher.summon()
        try await enterFiles(launcher)
        try await eventually { !launcher.results.isEmpty }

        #expect(launcher.results.map(\.result.id) == ["off", "b", "a"])
        #expect(launcher.selectedResult?.result.id == "b")
    }

    /// A Rex-like Plugin answering at the Root with a problem, and its "Run in Rex" Command, beside
    /// another Plugin's Results.
    func rootLauncher() -> Launcher {
        let rex = FakePlugin(id: "rex", results: [
            result("tab", "run tests"),
            informational("not-found", "Rex not found"),
        ], commands: [command("run", "Run in Rex")])
        let apps = FakePlugin(id: "apps", results: [result("runner", "Runner"), result("rexer", "Rexer")])
        let launcher = Launcher(registry: PluginRegistry([apps, rex]))
        launcher.summon()
        return launcher
    }

    @Test func atTheRootInformationalResultsShowDirectlyBelowTheirPluginsMatchingCommand() async throws {
        let launcher = rootLauncher()

        launcher.setQuery("run")
        try await eventually { launcher.results.count == 4 }

        // Ranked: "Runner" (prefix, shorter), "run tests" (prefix), "Run in Rex" (prefix, longer); the
        // informational Result goes straight under the Command.
        #expect(launcher.results.map(\.result.id) == ["runner", "tab", "run", "not-found"])
    }

    @Test func atTheRootInformationalResultsAreHiddenWhenNoCommandOfTheirPluginMatches() async throws {
        let launcher = rootLauncher()

        launcher.setQuery("not found") // matches only the informational Result's own title
        try await settle()

        #expect(launcher.results.isEmpty)
    }

    @Test func selectionMovementSkipsInformationalResultsAtTheRoot() async throws {
        let launcher = rootLauncher()
        launcher.setQuery("run")
        try await eventually { launcher.results.count == 4 }

        var seen: [String?] = []
        for _ in 0..<4 {
            launcher.handle(.down)
            seen.append(launcher.selectedResult?.result.id)
        }

        #expect(seen == ["tab", "run", "runner", "tab"])
    }
}
