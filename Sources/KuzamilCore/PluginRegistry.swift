/// The Plugins compiled into the app, and which of them are on.
public struct PluginRegistry: Sendable {
    public let all: [any Plugin]
    private let isTurnedOn: @Sendable (String) -> Bool

    /// - Parameter isTurnedOn: asked for each Plugin that can be turned off, by id, every time the
    ///   Launcher is summoned. Defaults to everything on.
    public init(_ plugins: [any Plugin], isTurnedOn: @escaping @Sendable (String) -> Bool = { _ in true }) {
        self.all = plugins
        self.isTurnedOn = isTurnedOn
    }

    /// Plugins turned on and off by `settings`, re-read every time the Launcher is summoned.
    public init(_ plugins: [any Plugin], settings: PluginSettings) {
        self.init(plugins, isTurnedOn: { settings.isTurnedOn($0) })
    }

    /// The Plugins that are turned on right now, in registry order.
    public func turnedOnPlugins() -> [any Plugin] {
        all.filter { !$0.canBeTurnedOff || isTurnedOn($0.id) }
    }

    /// The Plugins the settings window offers a switch for: every one but the built-in Kuzamil Plugin.
    public var switchable: [any Plugin] {
        all.filter(\.canBeTurnedOff)
    }
}
