// swift-tools-version: 6.2
import PackageDescription
import Foundation

let excluded = ["AGENTS.md", "README.md", "Dockerfile", "Dexy.xcodeproj", "DexyTests", "DexyUITests",
                "Web", "docs", "scripts", "Packages", "Dexy/Fixtures", "Dexy/App", "Dexy/Presentation"]
    .filter { FileManager.default.fileExists(atPath: $0) }

let package = Package(
    name: "DexyWeb",
    platforms: [.macOS(.v15)],
    dependencies: [
        .package(path: "Packages/DexyCore"),
        .package(url: "https://github.com/vapor/vapor.git", from: "4.119.0")
    ],
    targets: [
        .executableTarget(
            name: "DexyWeb",
            dependencies: ["DexyCore", .product(name: "Vapor", package: "vapor")],
            path: ".",
            exclude: excluded,
            sources: ["Server", "Dexy/SessionPlugins", "Dexy/Session"]
        )
    ]
)
