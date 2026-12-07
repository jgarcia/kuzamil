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

    @Test func aModifierHeldWhenTheLauncherWasDismissedIsForgottenByTheNextSummon() async throws {
        let (launcher, _) = try await launcher([result("one", "a one")])

        launcher.hold(.command)
        launcher.dismiss()
        launcher.summon()

        #expect(launcher.heldModifier == nil)
        #expect(launcher.keycaps.isEmpty)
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

    // MARK: ⌘1–9

    @Test func commandNumberRunsThePrimaryActionOfTheNthSelectableResultSkippingInformationalOnes() async throws {
        let (launcher, plugin) = try await launcherInScope([
            result("one", "a one", secondary: [.command: reveal]),
            informational("info", "a"),
            result("two", "a two"),
            result("three", "a three"),
        ])
        #expect(launcher.results.map(\.result.id) == ["info", "one", "two", "three"])

        launcher.handle(.number(2))
        try await eventually { !plugin.performed.isEmpty }

        #expect(plugin.performed.map(\.resultID) == ["two"])
        #expect(plugin.performed.map(\.actionID) == ["open"])
        #expect(launcher.selection?.resultID == "two")
    }

    @Test func commandNumberBeyondTheSelectableResultsDoesNothing() async throws {
        let (launcher, plugin) = try await launcherInScope([result("one", "a one"), informational("info", "a note")])

        launcher.handle(.number(2))
        try await settle()

        #expect(plugin.performed.isEmpty)
        #expect(launcher.selection?.resultID == "one")
    }

    @Test func keycapsNumberTheFirstNineSelectableResultsOnlyWhileCommandIsHeld() async throws {
        let many = (1...11).map { result("r\($0)", "a \($0)") }
        let (launcher, _) = try await launcherInScope([informational("info", "a")] + many)

        let resting = launcher.keycaps
        launcher.hold(.option)
        let option = launcher.keycaps
        launcher.hold(.command)

        #expect(resting.isEmpty)
        #expect(option.isEmpty)
        // In displayed order: no keycap on the informational row, 1–9, then none on the last two.
        #expect(launcher.results.map { launcher.keycaps[$0.id] } == [nil, 1, 2, 3, 4, 5, 6, 7, 8, 9, nil, nil])
    }

    @Test func aResultWithoutSecondaryActionsShowsNoFaintGlyphs() async throws {
        let (launcher, _) = try await launcher([result("one", "a one")])

        #expect(launcher.actionHint == .action(label: "Open", key: "↩", modifiersWithActions: []))
    }
}
