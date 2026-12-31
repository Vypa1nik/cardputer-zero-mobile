// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "ZeroKit",
    defaultLocalization: "en",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "ZeroKit", targets: ["ZeroKit"])],
    targets: [
        .target(name: "ZeroKit", resources: [.process("Resources")]),
        .testTarget(name: "ZeroKitTests", dependencies: ["ZeroKit"]),
    ]
)
