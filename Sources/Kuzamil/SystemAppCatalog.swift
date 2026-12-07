import AppKit
import KuzamilCore

/// The installed applications on this Mac, found by scanning the standard Applications folders.
actor SystemAppCatalog: AppCatalog {
    private static let folders: [URL] = [
        URL(filePath: "/Applications"),
        URL(filePath: "/Applications/Utilities"),
        URL(filePath: "/System/Applications"),
        URL(filePath: "/System/Applications/Utilities"),
        URL(filePath: "/System/Library/CoreServices/Applications"),
        FileManager.default.homeDirectoryForCurrentUser.appending(path: "Applications"),
    ]

    /// How long a scan is reused, so typing doesn't rescan the disk on every keystroke.
    private static let maxAge: Duration = .seconds(30)

    private var cached: [InstalledApp] = []
    private var scannedAt: ContinuousClock.Instant?

    func installedApps() -> [InstalledApp] {
        if let scannedAt, ContinuousClock.now - scannedAt < Self.maxAge { return cached }
        cached = Self.scan()
        scannedAt = .now
        return cached
    }

    func launch(bundleID: String) async {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        _ = try? await NSWorkspace.shared.openApplication(at: url, configuration: configuration)
    }

    private static func scan() -> [InstalledApp] {
        var seen = Set<String>()
        var apps: [InstalledApp] = []
        for folder in folders {
            let urls = (try? FileManager.default.contentsOfDirectory(
                at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]
            )) ?? []
            for url in urls where url.pathExtension == "app" {
                guard let bundle = Bundle(url: url), let bundleID = bundle.bundleIdentifier,
                      seen.insert(bundleID).inserted
                else { continue }
                let name = FileManager.default.displayName(atPath: url.path).replacing(/\.app$/, with: "")
                apps.append(InstalledApp(bundleID: bundleID, name: name, path: url.path))
            }
        }
        return apps.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}
