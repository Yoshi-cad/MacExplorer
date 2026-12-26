// swift-tools-version:5.9
import PackageDescription
let package = Package(
    name: "MacExplorer",
    platforms: [.macOS(.v13)],
    targets: [
        .target(name: "ExplorerCore"),
        .executableTarget(name: "MacExplorer", dependencies: ["ExplorerCore"]),
        .testTarget(name: "ExplorerCoreTests", dependencies: ["ExplorerCore"]),
    ]
)
