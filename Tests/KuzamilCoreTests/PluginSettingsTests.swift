import Foundation
import KuzamilCore
import Testing

/// Turning Plugins on and off from settings, driven through the Launcher with settings in a
/// throwaway UserDefaults suite.
@MainActor
struct PluginSettingsTests {
    let suite = "kuzamil.tests.\(UUID().uuidString)"
    var defaults: UserDefaults { UserDefaults(suiteName: suite)! }

    /// Summons, types `text`, waits for Results and returns the titles shown.
    func titles(for text: String, in launcher: Launcher) async throws -> [String] {
        if launcher.isOpen { launcher.dismiss() }
        launcher.summon()
        launcher.setQuery(text)
        try await settle()
        return launcher.results.map(\.result.title)
    }

    @Test func everyPluginIsOnUntilTurnedOff() {
        let settings = PluginSettings(defaults: defaults)

        #expect(settings.isTurnedOn("rex"))
        settings.setTurnedOn("rex", false)
        #expect(!settings.isTurnedOn("rex"))
        #expect(settings.isTurnedOn("files"))
    }

    @Test func settingsAreKeptInUserDefaults() {
        PluginSettings(defaults: defaults).setTurnedOn("rex", false)

        #expect(!PluginSettings(defaults: defaults).isTurnedOn("rex"))
    }

    @Test func aTurnedOffPluginContributesNoResultsAndNoCommands() async throws {
        let rex = FakePlugin(id: "rex", results: [result("tab", "Rex tab")], commands: [command("run", "Run in Rex")])
        let apps = FakePlugin(id: "apps", results: [result("app", "Reminders")])
        let settings = PluginSettings(defaults: defaults)
        settings.setTurnedOn("rex", false)
        let launcher = Launcher(registry: PluginRegistry([rex, apps], settings: settings))

        #expect(try await titles(for: "r", in: launcher) == ["Reminders"])
    }

    @Test func turningAPluginOffTakesEffectOnTheNextSummon() async throws {
        let rex = FakePlugin(id: "rex", results: [result("tab", "Rex tab")], commands: [command("run", "Run in Rex")])
        let settings = PluginSettings(defaults: defaults)
        let launcher = Launcher(registry: PluginRegistry([rex], settings: settings))
        #expect(try await titles(for: "r", in: launcher) == ["Rex tab", "Run in Rex"])

        settings.setTurnedOn("rex", false)
        launcher.setQuery("re")
        try await settle()
        let whileOpen = launcher.results.map(\.result.title)

        #expect(whileOpen == ["Rex tab", "Run in Rex"])
        #expect(try await titles(for: "r", in: launcher) == [])
        settings.setTurnedOn("rex", true)
        #expect(try await titles(for: "r", in: launcher) == ["Rex tab", "Run in Rex"])
    }

    @Test func aTurnedOffPluginGetsNoSummonedOrDismissedHooks() async throws {
        let rex = FakePlugin(id: "rex")
        let settings = PluginSettings(defaults: defaults)
        settings.setTurnedOn("rex", false)
        let launcher = Launcher(registry: PluginRegistry([rex], settings: settings))

        launcher.summon()
        launcher.dismiss()
        try await settle()

        #expect(rex.events.isEmpty)
    }

    @Test func aTurnedOffPluginsHistoryIsKeptSoTurningItBackOnRestoresItsRanking() async throws {
        let rex = FakePlugin(id: "rex", results: [result("notes", "Notes tab"), result("pad", "Notepad tab")])
        let settings = PluginSettings(defaults: defaults)
        let launcher = Launcher(registry: PluginRegistry([rex], settings: settings), history: PickHistory())
        #expect(try await titles(for: "note", in: launcher) == ["Notes tab", "Notepad tab"])
        launcher.handle(.down)
        launcher.handle(.enter())
        try await eventually { !launcher.isOpen }

        settings.setTurnedOn("rex", false)
        #expect(try await titles(for: "note", in: launcher) == [])
        settings.setTurnedOn("rex", true)

        #expect(try await titles(for: "note", in: launcher) == ["Notepad tab", "Notes tab"])
    }

    @Test func clearHistoryForgetsEveryPickAcrossPlugins() async throws {
        let rex = FakePlugin(id: "rex", results: [result("notes", "Notes tab"), result("pad", "Notepad tab")])
        let history = PickHistory()
        let launcher = Launcher(registry: PluginRegistry([rex], settings: PluginSettings(defaults: defaults)), history: history)
        _ = try await titles(for: "note", in: launcher)
        launcher.handle(.down)
        launcher.handle(.enter())
        try await eventually { !launcher.isOpen }

        history.clear()

        #expect(try await titles(for: "note", in: launcher) == ["Notes tab", "Notepad tab"])
    }

    @Test func theSettingsWindowListsEveryPluginThatCanBeTurnedOffButNotKuzamil() {
        let registry = PluginRegistry(
            [FakePlugin(id: "apps"), FakePlugin(id: "rex"), KuzamilPlugin(app: FakeKuzamilApp())],
            settings: PluginSettings(defaults: defaults)
        )

        #expect(registry.switchable.map(\.id) == ["apps", "rex"])
    }
}
