// swift-tools-version:5.9
// PROTOTYPE — throwaway. Answers "Prototype: the Reveal from the notch on the MacBook Pro" (jgarcia/kuzamil#5)
// and "Prototype: the Reveal from the top-center Origin on a non-notched screen" (jgarcia/kuzamil#8).
// Run: swift run --package-path prototypes/reveal
import PackageDescription

let package = Package(
    name: "RevealPrototype",
    platforms: [.macOS(.v14)],
    targets: [.executableTarget(name: "RevealPrototype", path: "Sources")]
)
