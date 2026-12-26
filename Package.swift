// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "tvBar",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "tvBar", targets: ["tvBar"]),
    ],
    targets: [
        .executableTarget(
            name: "tvBar",
            path: "Sources/tvBar"
        ),
        .executableTarget(
            name: "MakeIcon",
            path: "Sources/MakeIcon"
        ),
    ]
)
