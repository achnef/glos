// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "GlosCore",
    platforms: [.iOS(.v16), .macOS(.v13)],
    products: [.library(name: "GlosCore", targets: ["GlosCore"])],
    targets: [
        .target(name: "GlosCore"),
        .testTarget(name: "GlosCoreTests", dependencies: ["GlosCore"]),
    ]
)
