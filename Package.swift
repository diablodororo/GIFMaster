// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "GIFMaster",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "GIFMaster", targets: ["GIFMaster"])],
    targets: [
        .target(name: "GIFCore"),
        .executableTarget(name: "GIFMaster", dependencies: ["GIFCore"]),
        .testTarget(name: "GIFCoreTests", dependencies: ["GIFCore"], resources: [.copy("Fixtures")])
    ]
)
