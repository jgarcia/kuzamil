import Foundation

/// A file or folder Spotlight found.
public struct SpotlightItem: Hashable, Sendable {
    public var path: String
    /// The file or folder's name, as on disk.
    public var name: String

    public init(path: String, name: String) {
        self.path = path
        self.name = name
    }
}

/// The Files Plugin's search dependency: a Spotlight name query.
public protocol SpotlightQuery: Sendable {
    /// Files and folders under `folder` whose names contain `text`, ignoring case and accents.
    /// May return more than that; the Plugin does its own matching and exclusions.
    func items(namesContaining text: String, in folder: String) async -> [SpotlightItem]
}

/// The Files Plugin's other outside dependency: doing things with a file.
public protocol FileWorkspace: Sendable {
    /// Opens the file (or folder) in its default app.
    func open(path: String) async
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
        guard query.scope?.commandID == Self.files.id, !text.isEmpty else {
            return AsyncStream { $0.finish() }
        }
        let (spotlight, home) = (spotlight, homeFolder)
        return AsyncStream { continuation in
            let task = Task {
                let items = await spotlight.items(namesContaining: text, in: home)
                guard !Task.isCancelled else { return continuation.finish() }
                let results = items
                    .filter { Self.matches($0.name, text) && Self.isSearchable($0.path, home: home) }
                    .map { Self.result(for: $0, home: home) }
                continuation.yield(ResultBatch(results))
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    public func perform(_ result: Result, action: Action) async -> Outcome {
        await workspace.open(path: result.id)
        return .dismiss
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
        let abbreviated = parent == home ? "~" : parent.hasPrefix(home + "/") ? "~" + parent.dropFirst(home.count) : parent
        return Result(
            id: item.path,
            title: item.name,
            subtitle: abbreviated,
            icon: .fileIcon(path: item.path),
            actions: .available(primary: open)
        )
    }
}
