// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "ChatDock",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "ChatDock", targets: ["ChatDock"]),
        .executable(name: "chatdock-mcp", targets: ["chatdock-mcp"]),
    ],
    targets: [
        .executableTarget(
            name: "ChatDock",
            path: "Sources/ChatDock",
            linkerSettings: [.linkedLibrary("sqlite3")]
        ),
        .executableTarget(
            name: "chatdock-mcp",
            path: "Sources/ChatDockMCP"
        ),
        .testTarget(
            name: "ChatDockTests",
            dependencies: ["ChatDock"],
            path: "Tests/ChatDockTests"
        ),
    ]
)
