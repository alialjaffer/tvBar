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
        .executableTarget(
            name: "tvBar",
            path: "Sources/tvBar"
        ),
        .executableTarget(
            name: "tvbar-cli",
            path: "Sources/tvBarCLI"
        ),
        .executableTarget(
            name: "MakeIcon",
            path: "Sources/MakeIcon"
        ),
    ]
)
