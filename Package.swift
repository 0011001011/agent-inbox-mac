// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AgentInbox",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "AgentInbox"),
        .testTarget(name: "AgentInboxTests", dependencies: ["AgentInbox"]),
    ]
)
