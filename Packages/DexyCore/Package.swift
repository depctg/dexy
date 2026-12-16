// swift-tools-version: 6.0
import PackageDescription

// Apple platforms use URLSession and Network.framework without extra dependencies.
var packages: [Package.Dependency] = []
var transport: [Target.Dependency] = []
#if os(Linux)
packages = [
    .package(url: "https://github.com/vapor/websocket-kit.git", from: "2.16.2"),
    .package(url: "https://github.com/apple/swift-nio.git", from: "2.78.0")
]
transport = [
    .product(name: "WebSocketKit", package: "websocket-kit"),
    .product(name: "NIOPosix", package: "swift-nio")
]
#endif

let package = Package(
    name: "DexyCore",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [.library(name: "DexyCore", targets: ["DexyCore"])],
    dependencies: packages,
    targets: [
        .target(name: "DexyCore", dependencies: transport),
        .testTarget(name: "DexyCoreTests", dependencies: ["DexyCore"])
    ]
)
