// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Backstage",
    platforms: [.macOS(.v26)],
    targets: [
        // Pure rules. No screen, no other apps, so everything here is testable with plain values.
        .target(name: "BackstageCore"),
        // The stand-in for `open`. Installed as ~/.backstage/bin/open.
        .executableTarget(name: "BackstageOpen", dependencies: ["BackstageCore"]),
        // The menu bar app.
        .executableTarget(
            name: "Backstage",
            dependencies: ["BackstageCore"],
            swiftSettings: [.defaultIsolation(MainActor.self)]
        ),
        .testTarget(name: "BackstageCoreTests", dependencies: ["BackstageCore"]),
        .testTarget(name: "BackstageTests", dependencies: ["Backstage", "BackstageOpen", "InvisibleApp"]),
        // A windowless app for the tests to open.
        .executableTarget(name: "InvisibleApp", path: "Tests/InvisibleApp"),
    ]
)
