import KuzamilCore
import Testing

@MainActor
struct SecondaryActionTests {
    private let reveal = Action(id: "reveal", label: "Reveal in Finder")
    private let copy = Action(id: "copy", label: "Copy Path")

    /// A summoned Launcher showing `results` for the query "a".
    private func launcher(_ results: [Result], outcome: Outcome = .stayOpen) async throws -> (Launcher, FakePlugin) {
        let plugin = FakePlugin(results: results)
        plugin.outcome = outcome
        let launcher = Launcher(registry: PluginRegistry([plugin]))
        launcher.summon()
        launcher.setQuery("a")
        try await eventually { !launcher.results.isEmpty }
        return (launcher, plugin)
    }

    // MARK: The selected row's label

    @Test func theSelectedRowNamesThePrimaryActionAndItsKeyWithFaintGlyphsForModifiersThatHaveActions() async throws {
        let (launcher, _) = try await launcher([result("one", "a one", secondary: [.option: copy, .command: reveal])])

        #expect(launcher.actionHint == .action(label: "Open", key: "↩", modifiersWithActions: [.command, .option]))
    }

    @Test func holdingAModifierSwitchesTheLabelToThatModifiersActionOrSaysThereIsNone() async throws {
        let (launcher, _) = try await launcher([result("one", "a one", secondary: [.command: reveal])])

        launcher.hold(.command)
        let command = launcher.actionHint
        launcher.hold(.option)
        let option = launcher.actionHint
        launcher.hold(nil)

        #expect(command == .action(label: "Reveal in Finder", key: "⌘↩", modifiersWithActions: []))
        #expect(option == .noAction(.option))
        #expect(launcher.actionHint == .action(label: "Open", key: "↩", modifiersWithActions: [.command]))
    }

    // MARK: Running secondary Actions

    @Test func modifierReturnRunsThatModifiersActionWithoutBeeping() async throws {
        let (launcher, plugin) = try await launcher([result("one", "a one", secondary: [.control: copy])])

        launcher.handle(.enter(.control))
        try await eventually { !plugin.performed.isEmpty }

        #expect(plugin.performed.map(\.actionID) == ["copy"])
        #expect(launcher.beeps == 0)
    }

    @Test func modifierReturnWithNoActionForThatModifierBeepsAndRunsNothing() async throws {
        let (launcher, plugin) = try await launcher([result("one", "a one", secondary: [.command: reveal])])

        launcher.handle(.enter(.shift))
        try await settle()

        #expect(launcher.beeps == 1)
        #expect(plugin.performed.isEmpty)
        #expect(launcher.isOpen)
    }

    @Test func clickingARowWithAModifierHeldRunsThatModifiersAction() async throws {
        let (launcher, plugin) = try await launcher([result("one", "a one"), result("two", "a two", secondary: [.command: reveal])])
        let two = try #require(launcher.results.first { $0.result.id == "two" })

        launcher.click(two.id, modifier: .command)
        try await eventually { !plugin.performed.isEmpty }

        #expect(plugin.performed.map(\.resultID) == ["two"])
        #expect(plugin.performed.map(\.actionID) == ["reveal"])
        #expect(launcher.selection == two.id)
    }

    @Test func clickingWithAModifierThatHasNoActionBeepsAndRunsNothing() async throws {
        let (launcher, plugin) = try await launcher([result("one", "a one")])

        launcher.click(launcher.results[0].id, modifier: .option)
        try await settle()

        #expect(launcher.beeps == 1)
        #expect(plugin.performed.isEmpty)
    }

    @Test func aResultWithoutSecondaryActionsShowsNoFaintGlyphs() async throws {
        let (launcher, _) = try await launcher([result("one", "a one")])

        #expect(launcher.actionHint == .action(label: "Open", key: "↩", modifiersWithActions: []))
    }
}
