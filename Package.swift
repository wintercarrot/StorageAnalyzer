// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "StorageAnalyzer",
    platforms: [.macOS(.v15)],
    targets: [
        .executableTarget(name: "StorageAnalyzer", path: "Sources/StorageAnalyzer",
                          swiftSettings: [.swiftLanguageMode(.v5)])
    ]
)
