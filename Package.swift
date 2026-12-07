// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "ChatDock",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "ChatDock",
            path: "Sources/ChatDock",
            linkerSettings: [.linkedLibrary("sqlite3")]
        ),
        .testTarget(
            name: "ChatDockTests",
            dependencies: ["ChatDock"],
            path: "Tests/ChatDockTests"
        ),
    ]
)
