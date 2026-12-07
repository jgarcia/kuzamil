import Foundation

/// A file or folder Spotlight found.
public struct SpotlightItem: Hashable, Sendable {
    public var path: String
    /// The file or folder's name, as on disk.
    public var name: String
    /// When the user last opened it, if Spotlight knows.
    public var lastUsed: Date?
    /// A folder (as opposed to a file, or a package such as an app, which counts as a file).
    public var isFolder: Bool

    public init(path: String, name: String, lastUsed: Date? = nil, isFolder: Bool = false) {
        self.path = path
        self.name = name
        self.lastUsed = lastUsed
        self.isFolder = isFolder
    }
}

/// Whether Spotlight can answer for a folder.
public enum SpotlightStatus: Hashable, Sendable {
    case ready
    /// Indexing is turned off for the folder's volume.
    case off
    /// Spotlight is still building its index, so answers may be incomplete.
    case indexing
}

/// The Files Plugin's search dependency: Spotlight queries restricted to a folder.
public protocol SpotlightQuery: Sendable {
    /// Files and folders under `folder` whose names contain `text`, ignoring case and accents.
    /// May return more than that; the Plugin does its own matching and exclusions.
    func items(namesContaining text: String, in folder: String) async -> [SpotlightItem]
    /// Files and folders under `folder` the user opened recently, with their last-used dates, in
    /// any order. May include items the Plugin excludes.
    func recentlyUsedItems(in folder: String) async -> [SpotlightItem]
    /// Whether Spotlight is on, and done indexing, for `folder`.
    func status(of folder: String) async -> SpotlightStatus
}

/// The Files Plugin's other outside dependency: doing things with a file.
public protocol FileWorkspace: Sendable {
    /// Opens the file (or folder) in its default app.
    func open(path: String) async
    /// Shows the file (or folder) selected in a Finder window.
    func revealInFinder(path: String) async
    /// Puts `text` on the clipboard.
    func copyToClipboard(_ text: String) async
}

/// The Plugin that searches file and folder names in the home folder, inside its Files Scope.
public final class FilesPlugin: Plugin {
    public let id = "files"
    public let displayName = "Files"
    public let description = "Search files and folders in your home folder"
    public let answersAtRoot = false

    private static let files = Command(
        id: "files", name: "Files", icon: .symbol(name: "doc.text.magnifyingglass"),
        placeholder: "Search files…", kind: .entersScope
    )
    private static let open = Action(id: "open", label: "Open")
    private static let reveal = Action(id: "reveal", label: "Reveal in Finder")
    private static let copyPath = Action(id: "copy-path", label: "Copy Path")
    /// ⌃↩ on a file: Run in Rex, working in the file's folder.
    private static let runInRexInParent = Action(id: "run-in-rex-in-parent", label: "Run in Rex…", handsOffTo: rexPluginID)
    /// ⌃↩ on a folder: Run in Rex, working in the folder itself.
    private static let runInRexInFolder = Action(id: "run-in-rex-in-folder", label: "Run in Rex…", handsOffTo: rexPluginID)
    private static let rexPluginID = "rex"
    private static let runInRexCommandID = "run-in-rex"

    public let commands = [files]
    private let spotlight: any SpotlightQuery
    private let workspace: any FileWorkspace
    private let homeFolder: String

    public init(spotlight: any SpotlightQuery, workspace: any FileWorkspace, homeFolder: String) {
        self.spotlight = spotlight
        self.workspace = workspace
        self.homeFolder = homeFolder
    }

    public func results(for query: Query) -> AsyncStream<ResultBatch> {
        let text = query.text
        guard query.scope?.commandID == Self.files.id else {
            return AsyncStream { $0.finish() }
        }
        let (spotlight, home) = (spotlight, homeFolder)
        return AsyncStream { continuation in
            let task = Task {
                let status = await spotlight.status(of: home)
                var batch: ResultBatch
                if status == .off {
                    batch = ResultBatch([Self.spotlightOff])
                } else {
                    batch = text.isEmpty
                        ? await Self.recentlyUsed(spotlight, home: home)
                        : await Self.search(text, spotlight, home: home)
                    if status == .indexing { batch.results.insert(Self.indexing, at: 0) }
                }
                guard !Task.isCancelled else { return continuation.finish() }
                continuation.yield(batch)
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Recently used files, most recent first, in that order.
    private static func recentlyUsed(_ spotlight: any SpotlightQuery, home: String) async -> ResultBatch {
        let items = await spotlight.recentlyUsedItems(in: home)
            .filter { isSearchable($0.path, home: home) }
            .sorted { ($0.lastUsed ?? .distantPast) > ($1.lastUsed ?? .distantPast) }
        return ResultBatch(items.map { result(for: $0, home: home) }, isPreOrdered: true)
    }

    /// Files and folders whose names match `text`, for the Launcher to rank.
    private static func search(_ text: String, _ spotlight: any SpotlightQuery, home: String) async -> ResultBatch {
        let items = await spotlight.items(namesContaining: text, in: home)
            .filter { matches($0.name, text) && isSearchable($0.path, home: home) }
        return ResultBatch(items.isEmpty ? [noMatch] : items.map { result(for: $0, home: home) })
    }

    private static let noMatch = Result(
        id: "no-match",
        title: "No files match",
        subtitle: "Only file and folder names in your home folder are searched",
        icon: .symbol(name: "magnifyingglass"),
        actions: .informational
    )

    private static let spotlightOff = Result(
        id: "spotlight-off",
        title: "Spotlight is off",
        subtitle: "Turn on Spotlight indexing for your startup disk to search files",
        icon: .symbol(name: "exclamationmark.triangle"),
        actions: .informational
    )

    private static let indexing = Result(
        id: "spotlight-indexing",
        title: "Spotlight is still indexing your home folder",
        subtitle: "Some files may be missing until it's done",
        icon: .symbol(name: "hourglass"),
        actions: .informational
    )

    public func perform(_ result: Result, action: Action) async -> Outcome {
        let path = result.id
        switch action.id {
        case Self.runInRexInParent.id: return runInRex(in: (path as NSString).deletingLastPathComponent)
        case Self.runInRexInFolder.id: return runInRex(in: path)
        case Self.reveal.id: await workspace.revealInFinder(path: path)
        case Self.copyPath.id: await workspace.copyToClipboard(path)
        default: await workspace.open(path: path)
        }
        return .dismiss
    }

    /// Hands off to the Rex Plugin's Run in Rex, working in `folder`.
    private func runInRex(in folder: String) -> Outcome {
        .enterScope(ScopeTarget(
            pluginID: Self.rexPluginID, commandID: Self.runInRexCommandID, parameters: ["cwd": folder],
            parameterText: Self.abbreviate(folder, home: homeFolder)
        ))
    }

    /// `path` with the home folder written as `~`.
    private static func abbreviate(_ path: String, home: String) -> String {
        path == home ? "~" : path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
    }

    /// The name contains the query anywhere, ignoring case and accents.
    private static func matches(_ name: String, _ text: String) -> Bool {
        name.range(of: text, options: [.caseInsensitive, .diacriticInsensitive]) != nil
    }

    /// Packages whose insides aren't the user's files (and, for apps, aren't files at all).
    private static let packageExtensions: Set<String> = [
        "app", "bundle", "framework", "plugin", "kext", "appex", "xpc", "prefpane", "qlgenerator",
        "photoslibrary", "musiclibrary", "tvlibrary", "imovielibrary", "fcpbundle", "logicx",
        "xcodeproj", "xcworkspace", "playground", "rtfd", "pages", "numbers", "key",
    ]

    /// Inside the home folder, but not in `~/Library`, not hidden, not inside a package, and not an app.
    private static func isSearchable(_ path: String, home: String) -> Bool {
        let homePrefix = home.hasSuffix("/") ? home : home + "/"
        guard path.hasPrefix(homePrefix) else { return false }
        let components = path.dropFirst(homePrefix.count).split(separator: "/")
        guard let last = components.last, components.first != "Library" else { return false }
        if components.contains(where: { $0.hasPrefix(".") }) { return false }
        if components.dropLast().contains(where: { packageExtensions.contains(pathExtension($0)) }) { return false }
        return pathExtension(last) != "app"
    }

    private static func pathExtension(_ component: Substring) -> String {
        (String(component) as NSString).pathExtension.lowercased()
    }

    private static func result(for item: SpotlightItem, home: String) -> Result {
        let parent = (item.path as NSString).deletingLastPathComponent
        return Result(
            id: item.path,
            title: item.name,
            subtitle: abbreviate(parent, home: home),
            icon: .fileIcon(path: item.path),
            actions: .available(primary: open, secondary: [
                .command: reveal, .option: copyPath, .control: item.isFolder ? runInRexInFolder : runInRexInParent,
            ])
        )
    }
}
