// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "TabbySwift",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "TabbyCore", targets: ["TabbyCore"]),
        .library(name: "TabbyTerminal", targets: ["TabbyTerminal"]),
        .executable(name: "TabbySwift", targets: ["TabbyApp"]),
        .executable(name: "TabbySelfTest", targets: ["TabbySelfTest"])
    ],
    targets: [
        .target(
            name: "TabbyCore",
            dependencies: [],
            path: "Sources/TabbyCore",
            resources: [
                .process("Resources")
            ],
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .target(
            name: "TabbyTerminal",
            dependencies: ["TabbyCore"],
            path: "Sources/TabbyTerminal",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .executableTarget(
            name: "TabbyApp",
            dependencies: ["TabbyCore", "TabbyTerminal"],
            path: "Sources/TabbyApp",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .executableTarget(
            name: "TabbySelfTest",
            dependencies: ["TabbyCore", "TabbyTerminal"],
            path: "Sources/TabbySelfTest",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .testTarget(
            name: "TabbyTests",
            dependencies: ["TabbyCore", "TabbyTerminal"],
            path: "Tests/TabbyTests",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        )
    ]
)
