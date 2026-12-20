# NotchBase

**高度可定制的高性能 macOS 刘海面板底座**

把指针移到屏幕顶部，就能看到你选的状态和卡片。小到刘海两侧各显示什么，大到跨屏唤起、分页和模块的独立偏好，都可以自己决定。开发者用 SwiftUI 写卡片，窗口、动画、布局、拖放和生命周期由 NotchBase 统一管理。

**1.4.0** · macOS 14+ · Swift 6 · SwiftUI + AppKit · [Apache-2.0](LICENSE)

[上手与升级](docs/USAGE.md) · [可选模块](docs/EXTRAS.md) · [多显示器](docs/DISPLAYS.md) · [模块开发](docs/MODULES.md) · [架构](docs/ARCHITECTURE.md) · [测试与分发](docs/RELEASING.md) · [路线图](docs/ROADMAP.md)

<p align="center">
  <img src="docs/notchbase-default.png" width="412" alt="展开的默认面板，上方为 CPU 与内存，下方为文件中转">
</p>

## 从两张卡片开始

首次启动默认开启两个基础模块。可以分别设置、移动或关闭，也可以全部换成自己的模块。升级时保留已保存的开关。

| 基础模块 | 可以做什么 |
| --- | --- |
| [CPU 与内存](Sources/NotchBase/BuiltIn/SystemMonitorModule.swift) | 查看总负载、核心占用和内存构成。刷新间隔可调，卡片和紧凑指示都隐藏后暂停采样。 |
| [文件中转](Sources/NotchBase/BuiltIn/FileShelfModule.swift) | 拖入文件或文件夹，再单独或批量拖到另一个应用。仅在内存里暂存引用，退出后清空列表，原件保留。 |

## 按需添加

打开「设置 → 模块与页面 → 可添加」，启用需要的卡片。七个[可选模块](docs/EXTRAS.md)都有独立设置，首次启动时全部关闭。

- **项目终端、常用入口、文字暂存**　从刘海回到仍在运行的 zsh 会话，打开常用项目，或在窗口之间带走一段保留缩进的代码。
- **专注计时、电池状态、日历日程、音乐控制**　安排下一轮专注，查看续航，浏览月历，按需连接日程或已运行的播放器。

<p align="center">
  <img src="docs/notchbase-modules.png" width="800" alt="七张可选卡片的外观示例，使用演示数据">
</p>

上图将卡片并排展示，使用演示数据。实际面板按你的排序和分页显示。[项目终端](docs/EXTRAS.md#项目终端)支持分屏和命令完成提醒。构建失败时按 ⇧⌘J 回到出错的命令，按住 ⌘ 点按输出中的文件路径。用 ⌘B 折叠日志、复制输出或填回命令，用 ⇧⌘P 保存一组项目标签。[查看命令块、编辑器联动和项目工作区](docs/TERMINAL.md)。

## 按自己的习惯配置

- **安排面板**　左右紧凑指示独立选择。把常用卡片放在首页，其他卡片分到后面，最多可设 6 页。点页码可以直接预览。
- **选择屏幕**　优先有刘海的屏幕、跟随鼠标，或指定一块显示器。在另一块屏幕打开时仍能取用刚才暂存的文件。
- **减少步骤**　右键点面板或打开菜单栏中的「快捷操作」，直接显示某张卡片、切换核心视图或添加文件。设置窗口内可按 ⌘K。
- **控制打扰**　调整悬停方式和延时，用图钉保持展开，或只从菜单唤起。普通面板不抢键盘焦点，动效跟随系统的「减弱动态效果」。

<p align="center">
  <img src="docs/notchbase-settings.png" width="738" alt="模块与页面设置，可调整模块顺序、独立偏好和页数">
</p>

## 性能怎么验证

面板隐藏时释放窗口，指针移动由系统事件驱动。只渲染当前页，切换形态时让持续可见的模块保持运行。系统采样在后台完成，一次发布一份快照。开合、翻页和内容变化统一处理，连续操作会跳过过期的等待。

[性能探针与测量范围](docs/RELEASING.md#性能基线)记录了两张基础卡片在停用、隐藏、显示和收起后的采样次数及资源变化。可以运行 `./scripts/benchmark.sh` 在本机复测。

## 安装与构建

已公开的下载件见 [GitHub Releases](https://github.com/xijuangu/NotchBase/releases)。请按实际版本选择架构并核对校验值。[使用指南](docs/USAGE.md) 包含本地包的安装、升级和回退方法。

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

模块随应用编译。把可信源码放在 Git 默认忽略的 `LocalModules/Sources/` 中，按[开发指南](docs/MODULES.md)注册后构建个人版。标准版不读取这个目录。

### 个人配置展示

<p align="center">
  <img src="docs/showcase/notchbase-compact.png" width="244" alt="个人配置示例，两侧显示资源占用和输入状态">
</p>
<p align="center">
  <img src="docs/showcase/notchbase-expanded.png" width="412" alt="个人配置示例，作者将 CPU 与内存和自用的输入法扩展放在同一页">
</p>

上图展示作者的自定义面板。**输入法管理仅为作者本机的扩展示例，公开源码与标准分发包均不包含它的实现。**

## 项目信息

[更新记录](CHANGELOG.md) · [反馈问题](https://github.com/xijuangu/NotchBase/issues) · [署名](NOTICE)

Copyright 2026 xijuangu。NotchBase 采用 [Apache License 2.0](LICENSE)。[DynamicNotchKit 1.1.0](https://github.com/mrkai77/DynamicNotchKit/tree/1.1.0) 和 [SwiftTerm 1.21.0](https://github.com/migueldeicaza/SwiftTerm/tree/v1.21.0) 的 MIT 许可收录在[第三方许可](THIRD_PARTY_NOTICES.txt)中。
