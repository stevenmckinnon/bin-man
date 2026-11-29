// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "BinMan",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "BinMan", targets: ["BinMan"]),
        // Sparkle, wrapped. The app doesn't link it: a built, released app loads this library at
        // run time (Updater.swift), so `BinMan --mcp`, `swift run`, tests and renders never load
        // Sparkle at all. scripts/build-app.sh embeds it in Contents/Frameworks.
        .library(name: "BinManUpdates", type: .dynamic, targets: ["BinManUpdates"]),
    ],
    dependencies: [
        // The one third-party dependency: in-app updates.
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.10.1"),
    ],
    targets: [
        // Pure logic: no SwiftUI, no AppKit but NSWorkspace (is an app installed?). Everything that touches the disk lives here and is tested.
        .target(
            name: "BinManCore",
            path: "Sources/BinManCore",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .executableTarget(
            name: "BinMan",
            dependencies: ["BinManCore"],
            path: "Sources/BinMan",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        // Talks to Sparkle and nothing else of ours; the app reaches it through a small C interface.
        .target(
            name: "BinManUpdates",
            dependencies: [.product(name: "Sparkle", package: "Sparkle")],
            path: "Sources/BinManUpdates",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "BinManCoreTests",
            dependencies: ["BinManCore"],
            path: "Tests/BinManCoreTests",
            // Real NDJSON captured from the Claude CLI (trimmed, private bits removed).
            resources: [.copy("Fixtures")],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
