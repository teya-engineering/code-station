// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "MenuBarApp",
    platforms: [
        .macOS(.v15)
    ],
    products: [
        .executable(name: "MenuBarApp", targets: ["MenuBarApp"]),
        .executable(name: "station-engine", targets: ["StationEngine"])
    ],
    dependencies: [
        .package(url: "https://github.com/migueldeicaza/SwiftTerm", from: "1.99.1"),
        .package(url: "https://github.com/apple/swift-nio", from: "2.105.0"),
        .package(url: "https://github.com/jpsim/Yams", from: "6.2.2"),
        .package(url: "https://github.com/swiftlang/swift-markdown", from: "0.9.0"),
        .package(url: "https://github.com/apple/swift-crypto", from: "5.4.0")
    ],
    targets: [
        // Sessions, agents and the engine that drives them, with no UI, so they can run
        // without the app.
        .target(
            name: "StationCore",
            dependencies: [
                .product(name: "SwiftTerm", package: "SwiftTerm"),
                .product(name: "NIOCore", package: "swift-nio"),
                .product(name: "NIOPosix", package: "swift-nio"),
                .product(name: "NIOHTTP1", package: "swift-nio"),
                .product(name: "NIOWebSocket", package: "swift-nio"),
                .product(name: "Yams", package: "Yams"),
                // CryptoKit on a Mac, so the app ships no second copy of it.
                .product(name: "Crypto", package: "swift-crypto", condition: .when(platforms: [.linux]))
            ],
            path: "Sources/StationCore",
            resources: [.process("Resources")]
        ),
        // The engine on its own, for a machine with no screen, such as a Linux server.
        // Clients reach it the way they reach the app's engine socket.
        .executableTarget(
            name: "StationEngine",
            dependencies: ["StationCore"],
            path: "Sources/StationEngine"
        ),
        .executableTarget(
            name: "MenuBarApp",
            dependencies: [
                "StationCore",
                .product(name: "SwiftTerm", package: "SwiftTerm"),
                .product(name: "NIOCore", package: "swift-nio"),
                .product(name: "NIOPosix", package: "swift-nio"),
                .product(name: "NIOHTTP1", package: "swift-nio"),
                .product(name: "NIOWebSocket", package: "swift-nio"),
                .product(name: "Yams", package: "Yams"),
                .product(name: "Markdown", package: "swift-markdown")
            ],
            path: "Sources/MenuBarApp",
            resources: [.process("Resources")]
        ),
        .testTarget(
            name: "MenuBarAppTests",
            dependencies: [
                "MenuBarApp",
                "StationCore",
                "StationEngine",
                .product(name: "NIOCore", package: "swift-nio"),
                .product(name: "NIOPosix", package: "swift-nio")
            ],
            path: "Tests/MenuBarAppTests"
        )
    ]
)
