// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Type4uIM",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "Type4uIM", targets: ["Type4uIM"]),
    ],
    dependencies: [
        .package(path: "../Type4uCore"),
        .package(url: "https://github.com/vChewing/IMKSwift", exact: "26.6.2"),
    ],
    targets: [
        .executableTarget(
            name: "Type4uIM",
            dependencies: [
                .product(name: "Type4uCore", package: "Type4uCore"),
                .product(name: "IMKSwift", package: "IMKSwift"),
            ],
            path: "Sources",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
