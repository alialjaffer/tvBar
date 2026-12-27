// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "tvBar",
    platforms: [.macOS("26.0")],
    products: [
        .executable(name: "tvBar", targets: ["tvBar"]),
        .executable(name: "tvbar-cli", targets: ["tvbar-cli"]),
    ],
    targets: [
        .target(
            name: "TVBarStorage",
            path: "Sources/TVBarStorage"
        ),
        .executableTarget(
            name: "tvBar",
            dependencies: ["TVBarStorage"],
            path: "Sources/tvBar"
        ),
        .executableTarget(
            name: "tvbar-cli",
            dependencies: ["TVBarStorage"],
            path: "Sources/tvBarCLI"
        ),
        .executableTarget(
            name: "MakeIcon",
            path: "Sources/MakeIcon"
        ),
        .testTarget(
            name: "tvBarTests",
            dependencies: ["tvBar", "tvbar-cli", "TVBarStorage"],
            path: "Tests/tvBarTests"
        ),
    ]
)
