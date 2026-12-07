import KuzamilCore
import Testing

/// Cross-Plugin handoffs: an Action of one Plugin entering another Plugin's Command Scope.
@MainActor
struct HandoffTests {
    let files = Command(id: "files", name: "Files", kind: .entersScope)
    let runInRex = Command(id: "run-in-rex", name: "Run in Rex", parameters: ["cwd"], kind: .entersScope)
    let handOff = Action(id: "run-in-rex", label: "Run in Rex…", handsOffTo: "rex")
    let reveal = Action(id: "reveal", label: "Reveal in Finder")

    /// A Files-like Plugin whose one Result hands off to Rex with ⌃↩, plus a Rex-like Plugin, turned
    /// on per `rexIsOn`, with Rex left out of the registry entirely if `rexIsMissing`.
    func launcher(rexIsOn: Bool = true, rexIsMissing: Bool = false) -> (Launcher, FakePlugin, FakePlugin) {
        let report = result("/Users/me/Work/report.txt", "report.txt", secondary: [.command: reveal, .control: handOff])
        let filesPlugin = FakePlugin(id: "files", answersAtRoot: false, results: [report], commands: [files])
        let rex = FakePlugin(id: "rex", answersAtRoot: false, commands: [runInRex])
        let plugins: [any Plugin] = rexIsMissing ? [filesPlugin] : [filesPlugin, rex]
        let launcher = Launcher(registry: PluginRegistry(plugins, isTurnedOn: { $0 != "rex" || rexIsOn }))
        launcher.summon()
        return (launcher, filesPlugin, rex)
    }

    func enterFilesAndFindReport(_ launcher: Launcher) async throws {
        launcher.setQuery("files")
        try await eventually { launcher.selectedResult?.command == files }
        launcher.handle(.enter())
        try await eventually { launcher.breadcrumb == ["Files"] }
        launcher.setQuery("rep")
        try await eventually { launcher.selectedResult?.result.id == "/Users/me/Work/report.txt" }
    }

    @Test func anActionHandsOffToAnotherPluginsScopeWithItsParameters() async throws {
        let (launcher, filesPlugin, rex) = launcher()
        let target = ScopeTarget(
            pluginID: "rex", commandID: "run-in-rex", parameters: ["cwd": "/Users/me/Work"], parameterText: "~/Work"
        )
        filesPlugin.outcome = .enterScope(target)
        nonisolated(unsafe) var asked: [Query] = []
        rex.respond { q, c in
            asked.append(q)
            c.finish()
        }
        try await enterFilesAndFindReport(launcher)

        launcher.handle(.enter(.control))

        try await eventually { launcher.breadcrumb.count == 2 }
        #expect(launcher.breadcrumb == ["Files", "Run in Rex · ~/Work"])
        #expect(launcher.query == "")
        #expect(filesPlugin.performed.map(\.actionID) == ["run-in-rex"])
        try await eventually { !asked.isEmpty }
        #expect(asked.last == Query(text: "", scope: target))
    }

    @Test func anActionHandingOffToATurnedOffPluginIsNotOffered() async throws {
        let (launcher, filesPlugin, _) = launcher(rexIsOn: false)
        try await enterFilesAndFindReport(launcher)

        #expect(launcher.selectedResult?.result.action(for: .control) == nil)
        #expect(launcher.selectedResult?.result.action(for: .command) == reveal) // others stay
        launcher.hold(.control)
        #expect(launcher.actionHint == .noAction(.control))
        launcher.handle(.enter(.control))
        try await settle()
        #expect(launcher.beeps == 1)
        #expect(filesPlugin.performed.isEmpty)
    }

    @Test func anActionHandingOffToAMissingPluginIsNotOffered() async throws {
        let (launcher, _, _) = launcher(rexIsMissing: true)
        try await enterFilesAndFindReport(launcher)

        #expect(launcher.selectedResult?.result.action(for: .control) == nil)
        #expect(launcher.selectedResult?.result.action(for: .command) == reveal)
    }

    @Test func aResultWhosePrimaryActionHandsOffToATurnedOffPluginIsNotShown() async throws {
        let only = Result(id: "x", title: "rex only", actions: .available(primary: handOff))
        let plugin = FakePlugin(id: "files", results: [only, result("y", "rex too")])
        let launcher = Launcher(registry: PluginRegistry([plugin]))
        launcher.summon()

        launcher.setQuery("rex")

        try await eventually { !launcher.results.isEmpty }
        try await settle()
        #expect(launcher.results.map(\.result.id) == ["y"])
    }
}
