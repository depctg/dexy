// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "DexyCore",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [.library(name: "DexyCore", targets: ["DexyCore"])],
    targets: [
        .target(name: "DexyCore"),
        .testTarget(name: "DexyCoreTests", dependencies: ["DexyCore"])
    ]
)
