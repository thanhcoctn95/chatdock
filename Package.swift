// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "ChatDock",
    platforms: [.macOS(.v14)],
    targets: [
        .target(
            name: "ChatDockShared",
            path: "Sources/ChatDockShared"
        ),
        .executableTarget(
            name: "ChatDock",
            dependencies: ["ChatDockShared"],
            path: "Sources/ChatDock",
            linkerSettings: [.linkedLibrary("sqlite3")]
        ),
        .executableTarget(
            name: "chatdock-mcp",
            dependencies: ["ChatDockShared"],
            path: "Sources/ChatDockMCP"
        ),
        .testTarget(
            name: "ChatDockTests",
            dependencies: ["ChatDock", "ChatDockShared"],
            path: "Tests/ChatDockTests"
        ),
    ]
)
