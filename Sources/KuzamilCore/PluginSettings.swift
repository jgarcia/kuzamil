import Foundation

/// Which Plugins the user turned on or off, kept in UserDefaults. Every Plugin is on until turned off.
public final class PluginSettings: @unchecked Sendable {
    // UserDefaults is thread-safe.
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func isTurnedOn(_ pluginID: String) -> Bool {
        defaults.object(forKey: Self.key(pluginID)) as? Bool ?? true
    }

    public func setTurnedOn(_ pluginID: String, _ isOn: Bool) {
        defaults.set(isOn, forKey: Self.key(pluginID))
    }

    /// The UserDefaults key holding whether `pluginID` is on.
    private static func key(_ pluginID: String) -> String {
        "plugin.\(pluginID).isOn"
    }
}
