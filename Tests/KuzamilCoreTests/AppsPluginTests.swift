import Foundation
import KuzamilCore
import Testing

final class FakeAppCatalog: AppCatalog, @unchecked Sendable {
    private let lock = NSLock()
    private let apps: [InstalledApp]
    private var _launched: [String] = []

    init(_ apps: [InstalledApp]) { self.apps = apps }

    var launched: [String] { lock.withLock { _launched } }

    func installedApps() async -> [InstalledApp] { apps }
    func launch(bundleID: String) async { lock.withLock { _launched.append(bundleID) } }
}

struct AppsPluginTests {
    let catalog = FakeAppCatalog([
        InstalledApp(bundleID: "com.apple.Safari", name: "Safari", path: "/Applications/Safari.app"),
        InstalledApp(bundleID: "com.apple.Notes", name: "Notes", path: "/System/Applications/Notes.app"),
    ])

    func rootResults(_ plugin: AppsPlugin, _ text: String) async -> [Result] {
        var last: [Result] = []
        for await batch in plugin.results(for: Query(text: text)) { last = batch.results }
        return last
    }

    @Test func answersAtTheRootWithInstalledAppsKeyedByBundleID() async {
        let plugin = AppsPlugin(catalog: catalog)

        let results = await rootResults(plugin, "sa")

        #expect(plugin.answersAtRoot)
        #expect(results.map(\.id) == ["com.apple.Safari", "com.apple.Notes"])
        #expect(results.map(\.title) == ["Safari", "Notes"])
        #expect(results.first?.icon == .fileIcon(path: "/Applications/Safari.app"))
        #expect(results.first?.action(for: nil)?.label == "Open")
    }

    @Test func openingAnAppLaunchesItByBundleIDAndDismisses() async throws {
        let plugin = AppsPlugin(catalog: catalog)
        let notes = try #require(await rootResults(plugin, "notes").first { $0.id == "com.apple.Notes" })

        let outcome = await plugin.perform(notes, action: try #require(notes.action(for: nil)))

        #expect(catalog.launched == ["com.apple.Notes"])
        #expect(outcome == .dismiss)
    }

    @Test @MainActor func appsAreFoundByNameThroughTheLauncher() async throws {
        let launcher = Launcher(registry: PluginRegistry([AppsPlugin(catalog: catalog)]))

        launcher.summon()
        launcher.setQuery("saf")
        try await eventually { !launcher.results.isEmpty }
        launcher.handle(.enter())
        try await eventually { !launcher.isOpen }

        #expect(catalog.launched == ["com.apple.Safari"])
    }
}
