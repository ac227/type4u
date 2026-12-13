// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Type4uCore",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "Type4uCore", targets: ["Type4uCore"]),
        .executable(name: "Type4uCoreTests", targets: ["Type4uCoreTests"]),
    ],
    targets: [
        .target(
            name: "Type4uCore",
            resources: [.process("Resources")],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        // A plain executable test runner: this machine only has Command Line
        // Tools, where neither XCTest nor the Swift Testing macro plugin load.
        .executableTarget(
            name: "Type4uCoreTests",
            dependencies: ["Type4uCore"],
            path: "Tests/Type4uCoreTests",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
