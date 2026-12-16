// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "DozeKit",
    platforms: [.macOS(.v14)],
    products: [.library(name: "DozeKit", targets: ["DozeKit"])],
    targets: [
        .target(name: "DozeKit"),
        .testTarget(name: "DozeKitTests", dependencies: ["DozeKit"]),
    ]
)
