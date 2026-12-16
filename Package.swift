// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "NotchBase",
    platforms: [
        .macOS(.v14)
    ],
    dependencies: [
        // 刘海窗口与动画层。固定在 1.1.0：这是实测过的版本，升级后请重新跑一遍 scripts/build_app.sh。
        .package(url: "https://github.com/mrkai77/DynamicNotchKit.git", exact: "1.1.0")
    ],
    targets: [
        .executableTarget(
            name: "NotchBase",
            dependencies: [
                .product(name: "DynamicNotchKit", package: "DynamicNotchKit")
            ],
            path: "Sources/NotchBase"
        )
    ]
)
