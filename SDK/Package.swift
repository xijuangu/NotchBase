// swift-tools-version: 6.0
import PackageDescription

// 供模块作者单独使用，只依赖 macOS SDK。
let package = Package(
    name: "NotchBaseSDK",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "NotchBaseSDK", targets: ["NotchBaseSDK"])
    ],
    targets: [
        .target(name: "NotchBaseSDK")
    ]
)
