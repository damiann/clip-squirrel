// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "ClipSquirrel",
    platforms: [.macOS(.v27)],
    products: [
        .executable(name: "ClipSquirrel", targets: ["ClipSquirrel"])
    ],
    targets: [
        .executableTarget(name: "ClipSquirrel")
    ]
)
