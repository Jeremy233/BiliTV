// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "BTRCore",
    platforms: [.tvOS(.v17), .macOS(.v14), .iOS(.v17)],
    products: [
        .library(name: "BTRCore", targets: ["BTRCore"]),
        .executable(name: "btr-bench", targets: ["btr-bench"]),
    ],
    targets: [
        .target(name: "BTRCore", resources: [.copy("Resources/cdn-hosts.json")]),
        .executableTarget(name: "btr-bench", dependencies: ["BTRCore"]),
        .testTarget(name: "BTRCoreTests", dependencies: ["BTRCore"], resources: [.copy("InitSegments")]),
    ],
    swiftLanguageModes: [.v5]
)
