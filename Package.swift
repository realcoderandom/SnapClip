// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SnapClip",
    defaultLocalization: "zh-Hans",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "SnapClipCore",
            targets: ["SnapClipCore"]
        ),
        .executable(
            name: "SnapClip",
            targets: ["SnapClipApp"]
        )
    ],
    targets: [
        .target(
            name: "SnapClipCore",
            path: "Sources/SnapClipCore",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("Carbon"),
                .linkedFramework("ScreenCaptureKit"),
                .linkedFramework("Vision"),
                .linkedLibrary("sqlite3")
            ]
        ),
        .executableTarget(
            name: "SnapClipApp",
            dependencies: ["SnapClipCore"],
            path: "Sources/SnapClipApp",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("ScreenCaptureKit"),
                .linkedFramework("Vision")
            ]
        ),
        .testTarget(
            name: "SnapClipCoreTests",
            dependencies: ["SnapClipCore"],
            path: "Tests/SnapClipCoreTests"
        )
    ]
)
