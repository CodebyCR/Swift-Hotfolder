// swift-tools-version: 6.2
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

/// Settings for every target: Swift 6 mode with complete concurrency checking, strict memory safety and the
/// upcoming features that become the default in a later language mode. Warnings are errors.
/// No `unsafeFlags`: they would forbid using this package as a dependency.
let strictSettings: [SwiftSetting] = [
    .strictMemorySafety(),
    .enableUpcomingFeature("ExistentialAny"),
    .enableUpcomingFeature("InternalImportsByDefault"),
    .enableUpcomingFeature("MemberImportVisibility"),
    .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
    .enableUpcomingFeature("InferIsolatedConformances"),
    .treatAllWarnings(as: .error),
]

let package = Package(
    name: "Swift-Hotfolder",
    // Linux and Windows need no entry here; the minimum is only declared for Apple platforms.
    platforms: [.macOS(.v14)],

    products: [
        .library(
            name: "Swift-Hotfolder",
            targets: ["Swift-Hotfolder"]
        )
    ],

    dependencies: [],

    targets: [
        .target(
            name: "Swift-Hotfolder",
            swiftSettings: strictSettings
        ),

        .testTarget(
            name: "Swift-HotfolderTests",
            dependencies: ["Swift-Hotfolder"],
            resources: [
                .process("Resources/watcher_config.json"),
            ],
            swiftSettings: strictSettings
        ),
    ],

    swiftLanguageModes: [.v6]
)
