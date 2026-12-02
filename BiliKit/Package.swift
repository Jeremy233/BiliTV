// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "BiliKit",
    platforms: [.tvOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "BiliKit", targets: ["BiliKit"]),
        .executable(name: "bilikit-cli", targets: ["bilikit-cli"]),
    ],
    targets: [
        .target(name: "BiliKit"),
        .executableTarget(name: "bilikit-cli", dependencies: ["BiliKit"]),
        .testTarget(
            name: "BiliKitTests",
            dependencies: ["BiliKit"],
            resources: [.copy("Fixtures")]
        ),
    ]
)
