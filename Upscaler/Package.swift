// swift-tools-version: 6.1
import PackageDescription

// The upscaling helper. It is its own package so that the app builds and tests without MLX,
// and its own program so that a model's memory goes back to the Mac the moment it finishes.
let package = Package(
    name: "Upscaler",
    platforms: [.macOS(.v15)],
    dependencies: [.package(url: "https://github.com/ml-explore/mlx-swift", exact: "0.33.1", traits: [])],
    targets: [
        .executableTarget(name: "pkupscale", dependencies: [
            .product(name: "MLX", package: "mlx-swift"), .product(name: "MLXFast", package: "mlx-swift"),
        ]),
    ],
    swiftLanguageModes: [.v5]
)
