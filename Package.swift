// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "LaunchGrid",
    defaultLocalization: "zh-Hans",
    platforms: [
        .macOS(.v26)
    ],
    products: [
        .library(
            name: "LaunchGridCore",
            targets: ["LaunchGridCore"]
        ),
        .executable(
            name: "LaunchGrid",
            targets: ["LaunchGrid"]
        )
    ],
    targets: [
        .target(
            name: "LaunchGridCore",
            path: "Sources/LaunchGridCore",
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .executableTarget(
            name: "LaunchGrid",
            dependencies: ["LaunchGridCore"],
            path: "Sources/LaunchGrid",
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .testTarget(
            name: "LaunchGridTests",
            dependencies: ["LaunchGridCore"],
            path: "Tests/LaunchGridTests",
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        )
    ]
)
