// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "blackboard",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(name: "blackboard", path: "Sources/blackboard")
    ]
)
