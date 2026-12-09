import Foundation

/// Finds the apps sitting directly in a list of folders, for the app catalog.
public enum AppFolderScan {
    /// The `.app` bundles directly inside `folders`, one per bundle ID (the first folder wins),
    /// sorted by name.
    ///
    /// An app the filesystem flags hidden still counts: since Ventura, `/Applications/Safari.app`
    /// is a symlink into the Safari cryptex carrying the BSD `hidden` flag. Only dot-named
    /// entries are skipped.
    public static func installedApps(in folders: [URL]) -> [InstalledApp] {
        var seen = Set<String>()
        var apps: [InstalledApp] = []
        for folder in folders {
            let urls = (try? FileManager.default.contentsOfDirectory(
                at: folder, includingPropertiesForKeys: nil
            )) ?? []
            for url in urls where url.pathExtension == "app" && !url.lastPathComponent.hasPrefix(".") {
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
