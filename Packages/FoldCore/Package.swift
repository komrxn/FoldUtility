// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "FoldCore",
    platforms: [.macOS(.v14)],
    products: [.library(name: "FoldCore", targets: ["FoldCore"])],
    targets: [
        .target(name: "FoldCore"),
        .testTarget(name: "FoldCoreTests", dependencies: ["FoldCore"]),
    ]
)
