// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Shot",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "Shot",
            path: "Sources/Shot",
            swiftSettings: [.swiftLanguageMode(.v5)]
        )
    ]
)
