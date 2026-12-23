// swift-tools-version: 5.9
import PackageDescription

// The engine: reading Messages, choosing texts, uploading, sign-in and the
// server's data. No views, so its tests run without launching the app:
//
//   swift test --package-path BridgeCore --scratch-path build/core
let package = Package(
    name: "BridgeCore",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "BridgeCore", targets: ["BridgeCore"]),
        .library(name: "BridgeDemo", targets: ["BridgeDemo"]),
    ],
    targets: [
        .target(name: "BridgeCore", resources: [.copy("Resources/senders.json")]),
        // An invented Messages database and Odit server, for the tests and for
        // running the app without anyone's data. Debug builds only.
        .target(name: "BridgeDemo", dependencies: ["BridgeCore"]),
        .testTarget(name: "BridgeCoreTests", dependencies: ["BridgeCore", "BridgeDemo"]),
    ]
)
