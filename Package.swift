// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "CursorUsageBar",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "CursorUsageBar", targets: ["CursorUsageBar"])
    ],
    targets: [
        .executableTarget(
            name: "CursorUsageBar",
            path: "Sources/CursorUsageBar"
        )
    ]
)
