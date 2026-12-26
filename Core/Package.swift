// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "YapstractCore",
    platforms: [.iOS("26.0"), .watchOS("26.0"), .macOS("26.0")],
    products: [.library(name: "YapstractCore", targets: ["YapstractCore"])],
    targets: [
        .target(name: "YapstractCore"),
        .testTarget(name: "YapstractCoreTests", dependencies: ["YapstractCore"]),
    ]
)
