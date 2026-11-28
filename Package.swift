// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "OpenQuik",
    platforms: [
        .macOS("14.2")
    ],
    products: [
        .library(
            name: "OpenQuikCore",
            targets: ["OpenQuikCore"]
        ),
        .executable(
            name: "OpenQuikApp",
            targets: ["OpenQuikApp"]
        )
    ],
    targets: [
        .target(
            name: "OpenQuikCore",
            path: "Sources/OpenQuikCore"
        ),
        .executableTarget(
            name: "OpenQuikApp",
            dependencies: ["OpenQuikCore"],
            path: "Sources/OpenQuikApp"
        ),
        .testTarget(
            name: "OpenQuikCoreTests",
            dependencies: ["OpenQuikCore"],
            path: "Tests/OpenQuikCoreTests"
        )
    ]
)
