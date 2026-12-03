// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "AssistBar",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "HACore"),  // pure logic + HA WebSocket client, no UI
        .executableTarget(name: "AssistBar", dependencies: ["HACore"]),
        .testTarget(name: "HACoreTests", dependencies: ["HACore"]),
    ]
)
