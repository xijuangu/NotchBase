# NotchBase

**高度可定制的高性能 macOS 刘海面板底座**

A highly customizable, high-performance notch framework for macOS.

你来决定刘海两侧显示什么、展开后有哪些卡片，以及每张卡片如何交互。NotchBase 负责窗口、分页、动效、配置和模块生命周期。用 SwiftUI 写好一张卡片，就能把它放进自己的面板。

**macOS 14+** · Swift 6 · SwiftUI + AppKit · [Apache-2.0](LICENSE)

[下载应用](https://github.com/xijuangu/NotchBase/releases/tag/v0.3.2) · [快速上手](docs/USAGE.md) · [接入模块](docs/MODULES.md) · [架构](docs/ARCHITECTURE.md) · [路线图](docs/ROADMAP.md)

<p align="center">
  <img src="docs/notchbase-default.png" width="412" alt="默认面板，上方为 CPU 与内存，下方为文件中转">
</p>

## 开箱即用的两个基础模块

首次启动默认开启两张卡片。它们和自定义模块使用相同的接口，可以分别配置、移动或关闭。升级时保留你手动设置的开关。

| 模块 | 可以做什么 |
| --- | --- |
| [CPU 与内存](Sources/NotchBase/BuiltIn/SystemMonitorModule.swift) | 查看总负载、各核心占用和内存构成。可调整刷新间隔，只有卡片或紧凑指示可见时才采样。 |
| [文件中转](Sources/NotchBase/BuiltIn/FileShelfModule.swift) | 把文件或文件夹拖到刘海，稍后单独或批量拖到其他应用。只在内存中暂存引用，退出后清空列表，原文件保留。 |

## 可以定制什么

| 方面 | 底座提供的能力 |
| --- | --- |
| 外观与布局 | 独立选择左右紧凑指示。卡片可排序、启停并分配到 1–6 页，内容超高时自动滚动。 |
| 唤起与交互 | 悬停显示提示、直接展开或手动唤起。可调整延时、固定面板、用鼠标或触控板翻页。无刘海时从主屏顶部中央唤起。 |
| 模块配置 | 模块按需提供自己的设置界面。底座统一管理入口、独立存储和恢复默认操作。 |
| 文件拖放 | 为声明接收能力的模块提供原生文件投放、单次路由、取消、卡片定位和拖出接口。文件交付后的行为由模块决定。 |

## 高性能设计

- **空闲时按事件唤起**。隐藏时不常驻面板窗口，不用定时器轮询鼠标位置。底座根据当前页面和紧凑指示通知模块何时开始或暂停工作。
- **减少无效的界面更新**。只渲染当前页，合并同一轮布局更新。切换形态时保留仍可见的模块，减少重复订阅。
- **连续操作可以接续**。快速进出刘海时跳过已经过期的展开等待。外壳统一处理开合、卡片高度与翻页过渡，跟随系统的「减弱动态效果」。

具体资源占用也取决于接入的模块。[架构与决策](docs/ARCHITECTURE.md) 解释了事件流、窗口层级与资源管理方式。

## 开始使用

[**下载 v0.3.2 · Apple Silicon**](https://github.com/xijuangu/NotchBase/releases/download/v0.3.2/NotchBase-v0.3.2-macOS-arm64.zip) · [SHA-256 校验文件](https://github.com/xijuangu/NotchBase/releases/download/v0.3.2/NotchBase-v0.3.2-macOS-arm64.zip.sha256)

预编译包适用于 macOS 14 及以上的 Apple Silicon Mac，仅含 arm64，使用本机临时签名（ad hoc），未经过 Apple 公证。macOS 可能阻止直接打开下载的应用。也可以从源码构建。

1. 下载并[核对校验值](docs/USAGE.md)，解压后将 `NotchBase.app` 拖进「应用程序」并打开。
2. 把鼠标移到刘海并点击展开。试着从访达拖一份文件到刘海，看到「松开」提示后放手，再从文件名拖到目标应用。
3. 点齿轮进入「模块与页面」，调整卡片顺序、页面和各自的设置。再次从访达打开应用也能进入设置。

## 个人配置展示

<p align="center">
  <img src="docs/showcase/notchbase-compact.png" width="244" alt="作者的个人配置，刘海两侧分别显示资源占用与输入状态">
</p>
<p align="center">
  <img src="docs/showcase/notchbase-expanded.png" width="412" alt="作者的个人配置，CPU 与内存和个人输入法扩展共用一页">
</p>

上图展示作者如何把基础模块和个人扩展放在同一页。**图中的输入法管理是作者的本机扩展，公开源码和下载包均不包含该扩展。** 当前模块随应用编译，接入自己的卡片请看[模块开发指南](docs/MODULES.md)。

## 编译自己的面板

需要 Git、Python 3、Swift 6 和 macOS SDK。支持完整 Xcode 和 Command Line Tools。首次构建需要下载固定版本的窗口库。

```bash
git clone https://github.com/xijuangu/NotchBase.git
cd NotchBase
./scripts/test.sh
./scripts/build_app.sh
```

| 构建 | 命令 | 产物 |
| --- | --- | --- |
| 标准版（含两个基础模块） | `./scripts/build_app.sh` | `build/NotchBase.app` |
| 个人配置 | `./scripts/build_app.sh --local` | `build/local/NotchBase.app` |

将自己的 Swift 源码放在 Git 默认忽略的 `LocalModules/Sources/` 下，在 `LocalModules.swift` 中注册模块。标准构建不读取此目录。参见[第一个模块](docs/MODULES.md)与[测试及发布流程](docs/RELEASING.md)。

## 项目信息

[更新记录](CHANGELOG.md) · [路线图](docs/ROADMAP.md) · [反馈问题](https://github.com/xijuangu/NotchBase/issues)

Copyright 2026 xijuangu。NotchBase 采用 [Apache License 2.0](LICENSE)，署名见 [NOTICE](NOTICE)。窗口库 [DynamicNotchKit 1.1.0](https://github.com/mrkai77/DynamicNotchKit/tree/1.1.0) 的 MIT 许可收录在[第三方许可](THIRD_PARTY_NOTICES.txt)中。
