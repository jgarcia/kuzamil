import Foundation
import KuzamilCore
import Testing

/// A scratch Applications folder on disk, removed when the test ends.
final class ScratchFolder {
    let url: URL

    init() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "AppFolderScanTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        // The temp directory sits behind the /var -> /private/var symlink; listings report the real path.
        // (resolvingSymlinksInPath() maps /private/var back to /var, so ask realpath.)
        let real = try #require(realpath(url.path, nil))
        defer { free(real) }
        self.url = URL(filePath: String(cString: real), directoryHint: .isDirectory)
    }

    deinit { try? FileManager.default.removeItem(at: url) }

    /// Writes a minimal app bundle and returns its URL.
    @discardableResult
    func app(_ fileName: String, bundleID: String, in subfolder: String? = nil) throws -> URL {
        let parent = subfolder.map { url.appending(path: $0) } ?? url
        let contents = parent.appending(path: fileName).appending(path: "Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        let plist: [String: Any] = ["CFBundleIdentifier": bundleID, "CFBundlePackageType": "APPL"]
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try data.write(to: contents.appending(path: "Info.plist"))
        return parent.appending(path: fileName)
    }
}

struct AppFolderScanTests {
    @Test func anAppBehindAHiddenFlaggedSymlinkIsStillListed() throws {
        // Safari's shape since Ventura: /Applications/Safari.app is a symlink into the Safari
        // cryptex, and the symlink itself carries the BSD hidden flag.
        let folder = try ScratchFolder()
        let cryptexSafari = try folder.app("Safari.app", bundleID: "com.apple.Safari", in: "Cryptex")
        try FileManager.default.createDirectory(
            at: folder.url.appending(path: "Applications"), withIntermediateDirectories: true
        )
        let safari = folder.url.appending(path: "Applications/Safari.app")
        try FileManager.default.createSymbolicLink(at: safari, withDestinationURL: cryptexSafari)
        try #require(lchflags(safari.path, UInt32(UF_HIDDEN)) == 0)

        let apps = AppFolderScan.installedApps(in: [folder.url.appending(path: "Applications")])

        #expect(apps == [InstalledApp(bundleID: "com.apple.Safari", name: "Safari", path: safari.path)])
    }

    @Test func aDotNamedAppIsNotListed() throws {
        let folder = try ScratchFolder()
        try folder.app(".Sneaky.app", bundleID: "com.example.Sneaky")
        let notes = try folder.app("Notes.app", bundleID: "com.apple.Notes")

        let apps = AppFolderScan.installedApps(in: [folder.url])

        #expect(apps == [InstalledApp(bundleID: "com.apple.Notes", name: "Notes", path: notes.path)])
    }

    @Test func onlyAppBundlesAreListed() throws {
        let folder = try ScratchFolder()
        try folder.app("Helper.bundle", bundleID: "com.example.Helper")
        try Data().write(to: folder.url.appending(path: "README.txt"))
        let notes = try folder.app("Notes.app", bundleID: "com.apple.Notes")

        let apps = AppFolderScan.installedApps(in: [folder.url])

        #expect(apps == [InstalledApp(bundleID: "com.apple.Notes", name: "Notes", path: notes.path)])
    }

    @Test func anAppInSeveralFoldersIsListedOnceFromTheFirstFolder() throws {
        let folder = try ScratchFolder()
        let first = try folder.app("Safari.app", bundleID: "com.apple.Safari", in: "Applications")
        try folder.app("Safari.app", bundleID: "com.apple.Safari", in: "System/Applications")

        let apps = AppFolderScan.installedApps(in: [
            folder.url.appending(path: "Applications"),
            folder.url.appending(path: "System/Applications"),
        ])

        #expect(apps == [InstalledApp(bundleID: "com.apple.Safari", name: "Safari", path: first.path)])
    }
}
