// swift-tools-version: 6.0
import PackageDescription

// Glue between BiliKit (API) and BTRCore (downloader + local HLS proxy).
// The tvOS app depends on this; `bili-play` is a macOS test player for end-to-end checks.
let package = Package(
    name: "BiliPlayback",
    platforms: [.tvOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "BiliPlayback", targets: ["BiliPlayback"]),
        .executable(name: "bili-play", targets: ["bili-play"]),
    ],
    dependencies: [
        .package(path: "../BiliKit"),
        .package(path: "../BTRCore"),
    ],
    targets: [
        .target(name: "BiliPlayback", dependencies: ["BiliKit", "BTRCore"]),
        .executableTarget(name: "bili-play", dependencies: ["BiliPlayback"]),
        .testTarget(name: "BiliPlaybackTests", dependencies: ["BiliPlayback"]),
    ],
    swiftLanguageModes: [.v5]
)
