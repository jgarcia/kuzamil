/// The Kuzamil Plugin's outside dependency: the app itself.
public protocol KuzamilApp: Sendable {
    func openSettings() async
    func quit() async
}

/// The built-in Plugin that carries the app's own Commands. Always on, so the settings stay reachable.
public final class KuzamilPlugin: Plugin {
    public let id = "kuzamil"
    public let displayName = "Kuzamil"
    public let description = "Kuzamil's own settings and quit"
    public let canBeTurnedOff = false
    public let answersAtRoot = false

    private static let settings = Command(id: "settings", name: "Kuzamil Settings", icon: .symbol(name: "gearshape"), kind: .runsAtOnce)
    private static let quit = Command(id: "quit", name: "Quit Kuzamil", icon: .symbol(name: "power"), kind: .runsAtOnce)

    public let commands = [settings, quit]
    private let app: any KuzamilApp

    public init(app: any KuzamilApp) {
        self.app = app
    }

    /// Only Commands: nothing to answer.
    public func results(for query: Query) -> AsyncStream<ResultBatch> {
        AsyncStream { $0.finish() }
    }

    public func perform(_ result: Result, action: Action) async -> Outcome { .stayOpen }

    public func run(_ command: Command) async -> Outcome {
        switch command.id {
        case Self.settings.id:
            await app.openSettings()
            return .dismiss
        case Self.quit.id:
            await app.quit()
            return .dismiss
        default:
            return .stayOpen
        }
    }
}
