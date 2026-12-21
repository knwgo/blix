// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "blix",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "BlixCore",
            targets: ["BlixCore"]
        ),
        .executable(
            name: "blix",
            targets: ["blix"]
        )
    ],
    targets: [
        .target(
            name: "BlixCore",
            dependencies: [],
            resources: [
                .copy("Resources/FilmLUTs")
            ]
        ),
        .executableTarget(
            name: "blix",
            dependencies: ["BlixCore"],
            resources: [
                .process("Resources")
            ]
        ),
        .executableTarget(
            name: "blix-verify",
            dependencies: ["BlixCore"]
        ),
        .testTarget(
            name: "BlixCoreTests",
            dependencies: ["BlixCore"]
        )
    ]
)
