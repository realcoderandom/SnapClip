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
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle.git", exact: "2.11.0")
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
            dependencies: [
                "SnapClipCore",
                .product(name: "Sparkle", package: "Sparkle")
            ],
            path: "Sources/SnapClipApp",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("ScreenCaptureKit"),
                .linkedFramework("Vision"),
                .unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])
            ]
        ),
        .testTarget(
            name: "SnapClipCoreTests",
            dependencies: ["SnapClipCore"],
            path: "Tests/SnapClipCoreTests"
        )
    ]
)
