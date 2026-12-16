// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "ProDock",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "ProDockCore",
            targets: ["ProDockCore"]
        ),
        .executable(
            name: "ProDockApp",
            targets: ["ProDockApp"]
        ),
        .executable(
            name: "prodock",
            targets: ["ProDockCLI"]
        )
    ],
    targets: [
        .target(
            name: "ProDockCore",
            dependencies: [],
            linkerSettings: [
                .linkedFramework("DiskArbitration"),
                .linkedFramework("Foundation")
            ]
        ),
        .executableTarget(
            name: "ProDockApp",
            dependencies: ["ProDockCore"],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("DiskArbitration"),
                .linkedFramework("UserNotifications")
            ]
        ),
        .executableTarget(
            name: "ProDockCLI",
            dependencies: ["ProDockCore"]
        ),
        .testTarget(
            name: "ProDockCoreTests",
            dependencies: ["ProDockCore"]
        )
    ]
)
