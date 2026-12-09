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
        cached = AppFolderScan.installedApps(in: Self.folders)
        scannedAt = .now
        return cached
    }

    func launch(bundleID: String) async {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        _ = try? await NSWorkspace.shared.openApplication(at: url, configuration: configuration)
    }
}
