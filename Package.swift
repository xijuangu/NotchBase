// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "NotchBase",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "NotchBaseSDK", targets: ["NotchBaseSDK"]),
        .executable(name: "NotchBase", targets: ["NotchBase"])
    ],
    dependencies: [
        // 刘海窗口与动画层。固定在 1.1.0：这是实测过的版本，升级后请重新跑一遍 scripts/build_app.sh。
        .package(url: "https://github.com/mrkai77/DynamicNotchKit.git", exact: "1.1.0")
    ],
    targets: [
        .target(name: "NotchBaseSDK", path: "SDK/Sources/NotchBaseSDK"),
        .executableTarget(
            name: "NotchBase",
            dependencies: [
                "NotchBaseSDK",
                .product(name: "DynamicNotchKit", package: "DynamicNotchKit")
            ],
            path: "Sources/NotchBase",
            exclude: ["SystemMonitor", "FileShelf", "QuickAccess", "TextShelf", "FocusTimer", "Calendar"]
                .map { "\($0)/module.json" },
            // 独立原生模块在加载时绑定宿主中同一份 SDK 的协议与实现。
            linkerSettings: [
                .unsafeFlags(["-Xlinker", "-exported_symbol", "-Xlinker", "_$s12NotchBaseSDK*",
                    "-Xlinker", "-exported_symbol", "-Xlinker", "_$s*SwiftUI*12NotchBaseSDKE*"])
            ]
        )
    ]
)
