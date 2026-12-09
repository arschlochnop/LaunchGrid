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
    dependencies: [
        .package(url: "https://github.com/arschlochnop/MacAppShell.git", from: "1.0.0")
    ],
    targets: [
        .target(
            name: "LaunchGridCore",
            path: "Sources/LaunchGridCore",
            resources: [
                .process("Resources")
            ],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .executableTarget(
            name: "LaunchGrid",
            dependencies: [
                "LaunchGridCore",
                .product(name: "MacAppShell", package: "MacAppShell"),
                .product(name: "MacAppShellCore", package: "MacAppShell")
            ],
            path: "Sources/LaunchGrid",
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .testTarget(
            name: "LaunchGridTests",
            dependencies: ["LaunchGridCore"],
            path: "Tests/LaunchGridTests",
            resources: [
                .process("Fixtures")
            ],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        )
    ]
)
