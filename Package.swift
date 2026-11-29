// swift-tools-version: 6.2
import PackageDescription

// Concurrency settings are spelled out per module (see skill: references/concurrency.md §1).
// - GitCore: library, NOT MainActor by default. Approachable concurrency is on, so heavy work is
//   explicitly marked `@concurrent`.
// - GitDesk (app): MainActor by default, approachable concurrency on.
let approachable: [SwiftSetting] = [
    .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
    .enableUpcomingFeature("InferIsolatedConformances"),
]

let package = Package(
    name: "GitDesk",
    defaultLocalization: "en",
    platforms: [.macOS(.v15)],
    products: [
        .executable(name: "GitDesk", targets: ["GitDesk"]),
        .library(name: "GitCore", targets: ["GitCore"]),
    ],
    dependencies: [
        // Auto-updates (the only third-party dependency).
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.9.0"),
    ],
    targets: [
        .target(
            name: "GitCore",
            swiftSettings: approachable
        ),
        .executableTarget(
            name: "GitDesk",
            dependencies: ["GitCore", .product(name: "Sparkle", package: "Sparkle")],
            swiftSettings: approachable + [.defaultIsolation(MainActor.self)],
            // The .app bundle (scripts/bundle.sh) ships Sparkle.framework in Contents/Frameworks.
            linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]
        ),
        .testTarget(
            name: "GitCoreTests",
            dependencies: ["GitCore"],
            swiftSettings: approachable
        ),
        .testTarget(
            name: "GitDeskTests",
            dependencies: ["GitDesk", "GitCore"],
            swiftSettings: approachable + [.defaultIsolation(MainActor.self)]
        ),
    ]
)
