// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "UpdateEngine",
    platforms: [
        .macOS("26.0")
    ],
    products: [
        .library(
            name: "UpdateEngine",
            targets: ["UpdateEngine"]
        ),
        .executable(
            name: "UpdateEngineTester",
            targets: ["UpdateEngineTester"]
        ),
        .executable(
            name: "UpdateEngineUITester",
            targets: ["UpdateEngineUITester"]
        )
    ],
    dependencies: [
        .package(url: "https://github.com/scinfu/SwiftSoup.git", exact: "2.13.5"),
        .package(url: "https://github.com/swiftlang/swift-markdown.git", from: "0.8.0")
    ],
    targets: [
        .target(
            name: "UpdateEngine",
            dependencies: [
                .product(name: "SwiftSoup", package: "SwiftSoup"),
                .product(name: "Markdown", package: "swift-markdown")
            ],
            path: "Sources/UpdateEngineCore"
        ),
        .executableTarget(
            name: "UpdateEngineTester",
            dependencies: ["UpdateEngine"],
            path: "Sources/UpdateEngineTester"
        ),
        .executableTarget(
            name: "UpdateEngineUITester",
            dependencies: ["UpdateEngine"],
            path: "Sources/UpdateEngineUITester"
        ),
        .testTarget(
            name: "UpdateEngineTests",
            dependencies: ["UpdateEngine"],
            path: "Tests/UpdateEngineTests"
        ),
    ]
)
