// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "ReboxKit",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "ReboxCore", targets: ["ReboxCore"]),
        .library(name: "ReboxUI", targets: ["ReboxUI"]),
    ],
    targets: [
        // Models, the Resend API, the local cache and syncing. No UI.
        .target(name: "ReboxCore"),
        // Every screen. The app target only adds the scenes.
        .target(name: "ReboxUI", dependencies: ["ReboxCore"], resources: [.copy("Fonts")]),
        // Renders the screens to PNG files with sample data, offscreen.
        .target(name: "ReboxSamples", dependencies: ["ReboxCore"]),
        .executableTarget(name: "ReboxSnapshots", dependencies: ["ReboxUI", "ReboxSamples"]),
        .testTarget(name: "ReboxCoreTests", dependencies: ["ReboxCore", "ReboxUI", "ReboxSamples"]),
    ],
    swiftLanguageModes: [.v6]
)
