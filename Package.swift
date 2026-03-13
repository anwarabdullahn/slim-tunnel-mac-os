// swift-tools-version: 6.2

import PackageDescription

let package = Package(
    name: "SlimMenuBarApp",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .library(
            name: "SlimCore",
            targets: ["SlimCore"]
        ),
        .executable(
            name: "SlimMenuBarApp",
            targets: ["SlimMenuBarApp"]
        )
    ],
    targets: [
        .target(
            name: "SlimCore"
        ),
        .executableTarget(
            name: "SlimMenuBarApp",
            dependencies: ["SlimCore"]
        ),
        .testTarget(
            name: "SlimCoreTests",
            dependencies: ["SlimCore"]
        )
    ]
)
