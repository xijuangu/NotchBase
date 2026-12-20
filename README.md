# NotchBase

**把常用工具放到 Mac 屏幕顶端，伸手就能用。**

从访达拖来几份文件，切到邮件再一起拖出去。等编译时看一眼各个核心，写完代码顺手开一轮专注。用完移开指针，面板就收起来，键盘焦点留在原来的窗口。

NotchBase 是用 SwiftUI 和 AppKit 构建的**高性能、可定制的 macOS 刘海面板底座**。九个随附模块，默认只开两个。你可以全部换掉，导入朋友分享的卡片，或用 SwiftUI 写自己的模块。无刘海的 Mac 和外接显示器也能用。

[**下载 v1.7.0 标准版**](https://github.com/xijuangu/NotchBase/releases/download/v1.7.0/NotchBase-v1.7.0-macOS-arm64-adhoc.zip) · [SHA-256](https://github.com/xijuangu/NotchBase/releases/download/v1.7.0/NotchBase-v1.7.0-macOS-arm64-adhoc.zip.sha256) · [上手与升级](docs/USAGE.md) · [安装别人分享的模块](docs/INSTALL-MODULES.md) · [开发模块](docs/MODULES.md)

macOS 14+ · Apple Silicon (arm64) · 临时签名，未经 Apple 公证 · [Apache-2.0](LICENSE)

<p align="center">
  <img src="docs/showcase/notchbase-files.png" width="412" alt="NotchBase 默认面板，上方查看 CPU 与内存，下方可将 3 项文件一起拖出">
</p>

## 第一次使用

1. **安装**　把 ZIP 和同名校验文件放在一起，在下载目录用终端运行下面的命令。确认输出为 `OK`，解压并把 `NotchBase.app` 拖到「应用程序」后打开。macOS 可能拦截未经公证的下载件，也可以[从源码构建](#安装与构建)。
2. **展开**　把指针移到屏幕顶部中央。有刘海时，点一下紧凑提示。无刘海时，面板直接展开。点图钉可让它保持打开。
3. **试一次中转**　把文件或文件夹拖到屏幕顶部，看到「松开」再放手。换到目标应用，拖走文件名或按住「拖出全部」。列表只在内存中保存引用，移出或清空列表会保留原件。
4. **换成自己的组合**　点齿轮进入「模块与页面」。在「未启用」里打开一个开关，点「预览面板」查看结果。也能从菜单栏图标进入设置。

```bash
shasum -a 256 -c NotchBase-v1.7.0-macOS-arm64-adhoc.zip.sha256
```

## 选择你要的工具

| 用途 | 随附模块 | 试试看 |
| --- | --- | --- |
| 默认开启 | [CPU 与内存](docs/USAGE.md#cpu-与内存) · [文件中转](docs/USAGE.md#文件中转) | 从总负载切换到分核心视图，或跨应用拖放一组文件。 |
| 减少来回切换 | [常用入口](docs/EXTRAS.md#常用入口) · [文字暂存](docs/EXTRAS.md#文字暂存) | 点一下打开常用目录。拖入几段文字，按需复制，保留代码缩进。 |
| 安排一天 | [专注计时](docs/EXTRAS.md#专注计时) · [日历日程](docs/EXTRAS.md#日历日程) | 开始 25 分钟专注，或翻月历确认日期。连接系统日程才需要授权。 |
| 随手查看 | [电池状态](docs/EXTRAS.md#电池状态) · [音乐控制](docs/EXTRAS.md#音乐控制) | 看剩余电量和预计可用时间，按需连接已运行的音乐或 Spotify。 |
| 回到项目 | [项目终端](docs/TERMINAL.md) | 在项目目录打开 zsh，⌘W 收起窗口，稍后从刘海继续原来的会话。 |

<p align="center">
  <img src="docs/notchbase-modules.png" width="800" alt="七张可选卡片使用演示数据并排展示，实际面板按页显示">
</p>

上图将七张卡片并排展示，使用演示数据。实际面板按你的顺序和分页显示。

### 只保留常用的

- **调节按钮**打开单个模块的设置。临时不用，关掉开关即可。点「…」可以排序或移除模块。从「已移除」选回时，原有偏好与页面位置会保留。请先保存临时内容，检查运行中的终端命令和计时。
- **页数菜单**可设置 1 到 6 页。多页时，给每张卡片分配页面，点页码预览。平时用触控板横扫即可翻页。
- **右键面板或点菜单栏图标**，直接选一个已启用的模块。设置窗口内按 ⌘K 也能打开快捷操作。
- **刘海与交互**里可以分别选择左右紧凑指示，调整悬停和收起时间，或让面板[跟随鼠标切换显示器](docs/DISPLAYS.md)。

<details>
<summary>查看「模块与页面」设置</summary>
<p align="center">
  <img src="docs/notchbase-settings.png" width="760" alt="九个随附模块的开关、独立设置和管理菜单">
</p>
</details>

## 怎样安装别人分享的模块

**标准版可以直接安装 `.notchmodule` 文件，无需 Xcode 或终端。** 解压下载包后，打开应用旁边的 `SharedCards` 文件夹，先试试「世界时钟」。

1. 双击 `WorldClock.notchmodule`。也可以打开「设置 → 模块与页面 → 导入…」，或把文件拖到设置里的模块列表。
2. 核对卡片的署名、版本和每一项内容，点「安装并启用」。点「查看卡片」即可在面板里找到它。
3. 想分享给朋友，在卡片的「… → 查看与导出…」里导出副本。以后打开新版文件，可以保留开关和页面位置更新。

<p align="center">
  <img src="docs/shared-cards.png" width="412" alt="三张可导入的示例卡片，分别显示世界时钟、Markdown 文本模板和项目网页">
</p>

共享卡片可组合时区、纯文本复制和 HTTPS 网页。文件中的署名未经认证，请核对复制内容和链接。预览不会执行脚本、联网或读取剪贴板。

**拿到的是 Swift 源码？** 如果模块支持无参初始化，将可信源码放入 `LocalModules/Cards/类型名/`，运行 `./scripts/build_app.sh --local` 即可自动注册。Swift 代码与应用共享权限，需自行核对来源。

[安装、更新与移除指南](docs/INSTALL-MODULES.md) · [自己写一张共享卡片](docs/INSTALL-MODULES.md#自己写一张卡片) · [下载示例](Examples/SharedCards)

## 为什么能保持轻量

面板按系统指针事件响应，隐藏后回收窗口。只呈现当前页需要的卡片，CPU 与内存卡片和紧凑指示都隐藏后停止采样。移除的随附模块在下次启动时跳过实例创建。底座不收集遥测。

[性能基线与复测方法](docs/RELEASING.md#性能基线)列出了默认模块在停用、隐藏、显示和收起后的实际采样次数及资源变化。想了解窗口、动画和拖放如何共用一套实现，可读[架构说明](docs/ARCHITECTURE.md)。

## 安装与构建

[GitHub Releases](https://github.com/xijuangu/NotchBase/releases) 提供标准版与校验文件。[使用指南](docs/USAGE.md)包含版本选择、安装和回退步骤。

从这份源码构建需要 Swift 6、macOS SDK、Git 和 Python 3。首次构建会获取固定版本的 DynamicNotchKit 和 SwiftTerm。进入仓库根目录后运行以下命令。

```bash
./scripts/test.sh
./scripts/build_app.sh
open build/NotchBase.app --args --settings
```

| 目标 | 命令 | 产物 |
| --- | --- | --- |
| 标准版 | `./scripts/build_app.sh` | `build/NotchBase.app` |
| 含本机源码的个人版 | `./scripts/build_app.sh --local` | `build/local/NotchBase.app` |
| 本地分发包 | `./scripts/package_release.sh` | `build/release/` 下的标准版 ZIP 与 SHA-256 |

两个版本共用偏好，切换前先退出正在运行的实例。构建和打包均不会自动安装。

## 用 SwiftUI 扩展

[NotchBaseSDK](SDK/Package.swift) 可独立引入，无需依赖窗口库。模块按需声明独立设置、文件或纯文本接收、快捷操作、临时展示和编辑窗口。运行 `./scripts/test_sdk.sh` 可单独编译 SDK、[字符统计示例](Examples/SelectionCard/Sources/SelectionCard/SelectionCard.swift) 和调用方。

Swift 模块随应用编译。个人版支持按类型名自动注册，也兼容原来的 `LocalModules/Sources/` 手写入口。标准版不读取个人源码目录。

<details>
<summary>查看一个个人配置示例</summary>


<p align="center">
  <img src="docs/showcase/notchbase-compact.png" width="244" alt="个人配置示例，两侧显示资源占用和输入状态">
</p>
<p align="center">
  <img src="docs/showcase/notchbase-expanded.png" width="412" alt="个人配置示例，作者将 CPU 与内存和自用的输入法扩展放在同一页">
</p>

上图展示作者的自定义面板。**输入法管理仅为作者本机的扩展示例，公开源码与标准分发包均不包含它的实现。**

</details>

## 项目信息

[更新记录](CHANGELOG.md) · [路线图](docs/ROADMAP.md) · [测试与分发](docs/RELEASING.md) · [反馈问题](https://github.com/xijuangu/NotchBase/issues) · [署名](NOTICE)

Copyright 2026 xijuangu。NotchBase 采用 [Apache License 2.0](LICENSE)。[DynamicNotchKit 1.1.0](https://github.com/mrkai77/DynamicNotchKit/tree/1.1.0) 和 [SwiftTerm 1.21.0](https://github.com/migueldeicaza/SwiftTerm/tree/v1.21.0) 的 MIT 许可收录在[第三方许可](THIRD_PARTY_NOTICES.txt)中。
