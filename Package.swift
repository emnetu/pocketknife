// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Pocketknife",
    platforms: [.macOS(.v15)],
    products: [
        .executable(name: "Pocketknife", targets: ["App"]),
        .executable(name: "FinderExtension", targets: ["FinderExtension"]),
    ],
    targets: [
        // What every tool is and where it appears. Extension-safe: Foundation and UniformTypeIdentifiers only.
        .target(name: "Registry"),
        // Engines, jobs, safety, providers. No UI.
        .target(name: "Core", dependencies: ["Registry"]),
        .executableTarget(name: "App", dependencies: ["Registry", "Core"]),
        .executableTarget(
            name: "FinderExtension",
            dependencies: ["Registry"],
            swiftSettings: [.unsafeFlags(["-application-extension"])],
            linkerSettings: [.unsafeFlags(["-Xlinker", "-e", "-Xlinker", "_NSExtensionMain", "-Xlinker", "-application_extension"])]
        ),
        .testTarget(name: "RegistryTests", dependencies: ["Registry"]),
        .testTarget(name: "CoreTests", dependencies: ["Core", "Registry"]),
    ],
    swiftLanguageModes: [.v5]
)
