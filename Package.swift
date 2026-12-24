// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "NotchFlow",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "NotchFlowCore",
            targets: ["NotchFlowCore"]
        ),
        .executable(
            name: "NotchFlowApp",
            targets: ["NotchFlowApp"]
        ),
        .executable(
            name: "notchflow",
            targets: ["NotchFlowCLI"]
        )
    ],
    targets: [
        .target(
            name: "NotchFlowCore",
            path: "Sources/NotchFlowCore"
        ),
        .executableTarget(
            name: "NotchFlowApp",
            dependencies: ["NotchFlowCore"],
            path: "Sources/NotchFlowApp",
            resources: [
                .copy("Resources/Brands"),
                .copy("Resources/MenuBar")
            ]
        ),
        .executableTarget(
            name: "NotchFlowCLI",
            dependencies: ["NotchFlowCore"],
            path: "Sources/NotchFlowCLI"
        ),
        .testTarget(
            name: "NotchFlowCoreTests",
            dependencies: ["NotchFlowCore", "NotchFlowCLI", "NotchFlowApp"],
            path: "Tests/NotchFlowCoreTests"
        )
    ]
)
