import Foundation
import KuzamilCore
import Testing

final class FakeKuzamilApp: KuzamilApp, @unchecked Sendable {
    private let lock = NSLock()
    private var _calls: [String] = []

    /// "openSettings" / "quit", in order.
    var calls: [String] { lock.withLock { _calls } }

    func openSettings() async { lock.withLock { _calls.append("openSettings") } }
    func quit() async { lock.withLock { _calls.append("quit") } }
}

struct KuzamilPluginTests {
    let app = FakeKuzamilApp()

    func command(_ plugin: KuzamilPlugin, named name: String) throws -> Command {
        try #require(plugin.commands.first { $0.name == name })
    }

    @Test func isAlwaysOnAndSaysItCantBeTurnedOff() {
        let plugin = KuzamilPlugin(app: app)
        let registry = PluginRegistry([plugin], isTurnedOn: { _ in false })

        #expect(!plugin.canBeTurnedOff)
        #expect(registry.turnedOnPlugins().map(\.id) == [plugin.id])
    }

    @Test func declaresKuzamilSettingsAndQuitKuzamilAsRunAtOnceCommands() {
        let plugin = KuzamilPlugin(app: app)

        #expect(plugin.commands.map(\.name) == ["Kuzamil Settings", "Quit Kuzamil"])
        #expect(plugin.commands.allSatisfy { $0.kind == .runsAtOnce && $0.icon != nil })
        #expect(!plugin.answersAtRoot)
    }

    @Test func kuzamilSettingsOpensTheSettingsWindowAndDismisses() async throws {
        let plugin = KuzamilPlugin(app: app)

        let outcome = await plugin.run(try command(plugin, named: "Kuzamil Settings"))

        #expect(app.calls == ["openSettings"])
        #expect(outcome == .dismiss)
    }

    @Test func quitKuzamilQuitsTheApp() async throws {
        let plugin = KuzamilPlugin(app: app)

        _ = await plugin.run(try command(plugin, named: "Quit Kuzamil"))

        #expect(app.calls == ["quit"])
    }

    @Test @MainActor func quitIsFoundByNameThroughTheLauncherEvenWithEveryOtherPluginOff() async throws {
        let launcher = Launcher(registry: PluginRegistry([KuzamilPlugin(app: app)], isTurnedOn: { _ in false }))

        launcher.summon()
        launcher.setQuery("quit")
        try await eventually { !launcher.results.isEmpty }
        launcher.handle(.enter())
        try await eventually { app.calls == ["quit"] }
    }
}
