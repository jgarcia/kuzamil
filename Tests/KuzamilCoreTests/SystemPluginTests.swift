import Foundation
import KuzamilCore
import Testing

final class FakeSystemPower: SystemPower, @unchecked Sendable {
    private let lock = NSLock()
    private var _calls: [String] = []
    private var _accepts = true

    /// "sleep" / "restart" / "shutDown" / "logOut", in order.
    var calls: [String] { lock.withLock { _calls } }
    /// Whether the system accepts what it's asked to do.
    var accepts: Bool {
        get { lock.withLock { _accepts } }
        set { lock.withLock { _accepts = newValue } }
    }

    private func record(_ call: String) -> Bool {
        lock.withLock {
            _calls.append(call)
            return _accepts
        }
    }

    func sleep() async -> Bool { record("sleep") }
    func restart() async -> Bool { record("restart") }
    func shutDown() async -> Bool { record("shutDown") }
    func logOut() async -> Bool { record("logOut") }
}

struct SystemPluginTests {
    let power = FakeSystemPower()

    @Test func declaresSleepRestartShutDownAndLogOutWithTheOtherWordsTheyAnswerTo() {
        let plugin = SystemPlugin(power: power)

        #expect(plugin.commands.map(\.name) == ["Sleep", "Restart", "Shut Down", "Log Out"])
        #expect(plugin.commands.map(\.kind) == [.runsAtOnce, .entersScope, .entersScope, .entersScope])
        #expect(plugin.commands.map(\.extraMatchFields) == [[], ["reboot"], ["shutdown", "power off"], ["sign out"]])
        #expect(plugin.commands.allSatisfy { $0.icon != nil && $0.appearsAtRoot })
        #expect(plugin.canBeTurnedOff)
        #expect(!plugin.answersAtRoot)
    }

    func command(_ plugin: SystemPlugin, named name: String) throws -> Command {
        try #require(plugin.commands.first { $0.name == name })
    }

    @Test func sleepDismissesAndTheMacSleepsOnlyOnceTheLauncherIsDismissed() async throws {
        let plugin = SystemPlugin(power: power)

        let outcome = await plugin.run(try command(plugin, named: "Sleep"))
        #expect(outcome == .dismiss)
        #expect(power.calls.isEmpty)

        await plugin.dismissed()
        #expect(power.calls == ["sleep"])

        await plugin.dismissed() // a later dismiss doesn't sleep again
        #expect(power.calls == ["sleep"])
    }

    @Test(arguments: [("Restart", "Restart Now"), ("Shut Down", "Shut Down Now"), ("Log Out", "Log Out Now")])
    @MainActor func eachConfirmScopeShowsItsOneResultWhateverIsTyped(name: String, confirm: String) async throws {
        let plugin = SystemPlugin(power: power)
        let launcher = Launcher(registry: PluginRegistry([plugin]))

        launcher.summon()
        launcher.setQuery(name)
        try await eventually { launcher.selectedResult?.command?.name == name }
        launcher.handle(.enter())
        try await eventually { launcher.results.map(\.result.title) == [confirm] }
        #expect(launcher.breadcrumb == [name])
        #expect(launcher.results.first?.result.subtitle == "Apps with unsaved changes can cancel")

        launcher.setQuery("zzz") // a stray keystroke can't hide it
        try await settle()
        #expect(launcher.results.map(\.result.title) == [confirm])
        #expect(power.calls.isEmpty)
    }

    func confirmResult(_ plugin: SystemPlugin, for name: String) async throws -> Result {
        let command = try command(plugin, named: name)
        var results: [Result] = []
        for await batch in plugin.results(for: Query(text: "", scope: ScopeTarget(pluginID: plugin.id, commandID: command.id))) {
            results += batch.results
        }
        return try #require(results.first)
    }

    @Test(arguments: [("Restart", "restart"), ("Shut Down", "shutDown"), ("Log Out", "logOut")])
    func pickingTheConfirmResultDoesItAndDismisses(name: String, call: String) async throws {
        let plugin = SystemPlugin(power: power)
        let confirm = try await confirmResult(plugin, for: name)

        let outcome = await plugin.perform(confirm, action: try #require(confirm.action(for: nil)))

        #expect(power.calls == [call])
        #expect(outcome == .dismiss)
    }

    @Test @MainActor func whenTheSystemRefusesTheActionFailsSoTheLauncherStaysOpenAndBeeps() async throws {
        power.accepts = false
        let launcher = Launcher(registry: PluginRegistry([SystemPlugin(power: power)]))

        launcher.summon()
        launcher.setQuery("Restart")
        try await eventually { launcher.selectedResult?.result.title == "Restart" }
        launcher.handle(.enter())
        try await eventually { launcher.results.map(\.result.title) == ["Restart Now"] }
        launcher.handle(.enter())
        try await eventually { launcher.beeps == 1 }

        #expect(power.calls == ["restart"])
        #expect(launcher.isOpen)
    }

    @Test @MainActor func rebootFindsRestartAndReturnTwiceRestartsTheMac() async throws {
        let launcher = Launcher(registry: PluginRegistry([SystemPlugin(power: power)]))

        launcher.summon()
        launcher.setQuery("reboot")
        try await eventually { launcher.selectedResult?.result.title == "Restart" }
        launcher.handle(.enter())
        try await eventually { launcher.results.map(\.result.title) == ["Restart Now"] }
        launcher.setQuery("x")
        try await settle()
        launcher.handle(.enter())
        try await eventually { !launcher.isOpen }

        #expect(power.calls == ["restart"])
    }
}
