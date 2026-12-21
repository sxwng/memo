// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Memo",
    platforms: [.macOS(.v15)],
    targets: [
        // What Memo and its connector for the Claude app share: Secret folders, folder names, what Claude last read.
        .target(
            name: "MemoShared",
            path: "Sources/MemoShared",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .executableTarget(
            name: "Memo",
            dependencies: ["MemoShared"],
            path: "Sources/Memo",
            swiftSettings: [.swiftLanguageMode(.v5), .enableUpcomingFeature("BareSlashRegexLiterals")]
        ),
        // The connector the Claude Mac app starts to read notes (see Sources/MemoConnector/main.swift).
        .executableTarget(
            name: "MemoConnector",
            dependencies: ["MemoShared"],
            path: "Sources/MemoConnector",
            swiftSettings: [.swiftLanguageMode(.v5), .enableUpcomingFeature("BareSlashRegexLiterals")]
        ),
    ]
)
