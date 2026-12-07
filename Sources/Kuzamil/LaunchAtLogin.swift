import Foundation
import ServiceManagement

/// Launching at login through the main-app login item service.
@MainActor
enum LaunchAtLogin {
    private static let didSetDefaultKey = "launchAtLogin.didSetDefault"

    static var isEnabled: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            do {
                if newValue { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            } catch {
                // Left as it was; the toggle re-reads the real status.
            }
        }
    }

    /// Turns launching at login on the first time the app launches; after that it's the user's choice.
    static func turnOnByDefaultOnFirstLaunch() {
        guard !UserDefaults.standard.bool(forKey: didSetDefaultKey) else { return }
        UserDefaults.standard.set(true, forKey: didSetDefaultKey)
        isEnabled = true
    }
}
