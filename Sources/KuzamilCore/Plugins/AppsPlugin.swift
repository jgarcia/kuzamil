/// An application the app catalog knows about.
public struct InstalledApp: Hashable, Sendable {
    public var bundleID: String
    public var name: String
    /// Where the app bundle lives, for its icon.
    public var path: String

    public init(bundleID: String, name: String, path: String) {
        self.bundleID = bundleID
        self.name = name
        self.path = path
    }
}

/// The Apps Plugin's outside dependency: what's installed, and launching it.
public protocol AppCatalog: Sendable {
    func installedApps() async -> [InstalledApp]
    /// Launches the app, or brings it forward if it's already running.
    func launch(bundleID: String) async
}

/// The built-in Plugin that launches applications from the Root.
public final class AppsPlugin: Plugin {
    public let id = "apps"
    public let displayName = "Apps"
    public let description = "Launch applications"
    public let answersAtRoot = true

    private static let open = Action(id: "open", label: "Open")
    private let catalog: any AppCatalog

    public init(catalog: any AppCatalog) {
        self.catalog = catalog
    }

    /// Every installed app; the Launcher does the matching.
    public func results(for query: Query) -> AsyncStream<ResultBatch> {
        let catalog = catalog
        return AsyncStream { continuation in
            let task = Task {
                let results = await catalog.installedApps().map { app in
                    Result(
                        id: app.bundleID,
                        title: app.name,
                        subtitle: app.path,
                        icon: .fileIcon(path: app.path),
                        actions: .available(primary: Self.open)
                    )
                }
                continuation.yield(ResultBatch(results))
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    public func perform(_ result: Result, action: Action) async -> Outcome {
        await catalog.launch(bundleID: result.id)
        return .dismiss
    }
}
