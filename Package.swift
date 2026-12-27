// swift-tools-version:5.9
import PackageDescription
let package = Package(
    name: "MacExplorer",
    platforms: [.macOS(.v13)],
    targets: [
        .target(name: "RenameCore"),
        .target(name: "ExplorerCore", dependencies: ["RenameCore"]),
        .executableTarget(name: "MacExplorer", dependencies: ["ExplorerCore", "RenameCore"]),
        .testTarget(name: "ExplorerCoreTests", dependencies: ["ExplorerCore", "RenameCore"]),
        .testTarget(name: "RenameCoreTests", dependencies: ["RenameCore"]),
    ]
)
