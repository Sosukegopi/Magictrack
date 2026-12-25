// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "MagicTrack",
    platforms: [
        .macOS(.v13),
    ],
    products: [
        .library(name: "MagicTrackCore", targets: ["MagicTrackCore"]),
        .library(name: "MagicTrackPlatform", targets: ["MagicTrackPlatform"]),
        .executable(name: "MagicTrack", targets: ["MagicTrack"]),
    ],
    targets: [
        .target(
            name: "MagicTrackCore",
            swiftSettings: [
                .enableExperimentalFeature("StrictConcurrency"),
            ]
        ),
        .target(
            name: "MagicTrackPlatform",
            dependencies: ["MagicTrackCore"],
            swiftSettings: [
                .enableExperimentalFeature("StrictConcurrency"),
            ]
        ),
        .executableTarget(
            name: "MagicTrack",
            dependencies: ["MagicTrackCore", "MagicTrackPlatform"],
            swiftSettings: [
                .enableExperimentalFeature("StrictConcurrency"),
            ]
        ),
        .target(
            name: "MagicTrackTestKit",
            path: "Tests/MagicTrackTestKit",
            swiftSettings: [
                .enableExperimentalFeature("StrictConcurrency"),
            ]
        ),
        .target(
            name: "MagicTrackCoreTests",
            dependencies: ["MagicTrackCore", "MagicTrackTestKit"],
            path: "Tests/MagicTrackCoreTests",
            swiftSettings: [
                .enableExperimentalFeature("StrictConcurrency"),
            ]
        ),
        .target(
            name: "MagicTrackPlatformTests",
            dependencies: ["MagicTrackCore", "MagicTrackPlatform", "MagicTrackTestKit"],
            path: "Tests/MagicTrackPlatformTests",
            swiftSettings: [
                .enableExperimentalFeature("StrictConcurrency"),
            ]
        ),
        .executableTarget(
            name: "MagicTrackTestRunner",
            dependencies: ["MagicTrackTestKit", "MagicTrackCoreTests", "MagicTrackPlatformTests"],
            path: "Tests/MagicTrackTestRunner",
            swiftSettings: [
                .enableExperimentalFeature("StrictConcurrency"),
            ]
        ),
    ]
)
