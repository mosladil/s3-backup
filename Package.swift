// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "S3Backup",
    platforms: [.macOS(.v26)],
    targets: [
        .executableTarget(
            name: "S3Backup",
            path: "Sources/S3Backup",
            swiftSettings: [.swiftLanguageMode(.v5)]
        )
    ]
)
