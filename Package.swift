// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Memo",
    platforms: [.macOS(.v15)],
    targets: [
        .executableTarget(
            name: "Memo",
            path: "Sources/Memo",
            swiftSettings: [.swiftLanguageMode(.v5), .enableUpcomingFeature("BareSlashRegexLiterals")]
        ),
    ]
)
