// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Kuzamil",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Kuzamil", targets: ["Kuzamil"]),
    ],
    dependencies: [
        .package(url: "https://github.com/sindresorhus/KeyboardShortcuts", from: "2.0.0"),
    ],
    targets: [
        // Headless: the Plugin protocol, Result, the Plugin registry, the Launcher engine and the
        // built-in Plugins. Must not import AppKit or SwiftUI.
        .target(name: "KuzamilCore"),
        // The app: windows, hotkey, and the outside-world adapters the Plugins depend on.
        .executableTarget(
            name: "Kuzamil",
            dependencies: ["KuzamilCore", "KeyboardShortcuts"]
        ),
        .testTarget(name: "KuzamilCoreTests", dependencies: ["KuzamilCore"]),
    ]
)
