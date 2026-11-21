// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "OpenDXRemastered",
    platforms: [
        .macOS("14.2")
    ],
    products: [
        .library(
            name: "OpenDXCore",
            targets: ["OpenDXCore"]
        ),
        .executable(
            name: "OpenDXApp",
            targets: ["OpenDXApp"]
        )
    ],
    targets: [
        .target(
            name: "OpenDXCore",
            path: "Sources/OpenDXCore"
        ),
        .executableTarget(
            name: "OpenDXApp",
            dependencies: ["OpenDXCore"],
            path: "Sources/OpenDXApp"
        ),
        .testTarget(
            name: "OpenDXCoreTests",
            dependencies: ["OpenDXCore"],
            path: "Tests/OpenDXCoreTests"
        )
    ]
)
