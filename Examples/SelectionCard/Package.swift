// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SelectionCard",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "SelectionCard", targets: ["SelectionCard"])
    ],
    dependencies: [
        .package(path: "../../SDK")
    ],
    targets: [
        .target(
            name: "SelectionCard",
            dependencies: [.product(name: "NotchBaseSDK", package: "SDK")]
        )
    ]
)
