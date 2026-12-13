// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "ScreenPreciseCore",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [.library(name: "ScreenPreciseCore", targets: ["ScreenPreciseCore"])],
    targets: [
        .target(name: "ScreenPreciseCore", path: "Sources/ScreenPrecise", sources: ["SessionCore.swift", "ReportFeatures.swift", "AttentionClassification.swift"]),
        .testTarget(name: "ScreenPreciseCoreTests", dependencies: ["ScreenPreciseCore"], path: "Tests/ScreenPreciseTests")
    ]
)
