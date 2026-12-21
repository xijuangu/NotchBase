# NotchBase

**把常用工具放在 Mac 屏幕顶端。**

从访达拖几份文件到刘海，切到邮件再一起拖进去。写作时存下几段引文，整理好思路后点一下就能复制。移开鼠标，面板自动收起，继续用刚才的窗口。

NotchBase 是一个高性能、可自定义的 macOS 刘海面板。你可以把常用卡片排在一起，移除用不到的模块，也可以导入朋友分享的卡片。没有刘海的 Mac 和外接显示器也能用。

[**下载 v1.7.0 标准版**](https://github.com/xijuangu/NotchBase/releases/download/v1.7.0/NotchBase-v1.7.0-macOS-arm64-adhoc.zip) · [SHA-256](https://github.com/xijuangu/NotchBase/releases/download/v1.7.0/NotchBase-v1.7.0-macOS-arm64-adhoc.zip.sha256) · [下载版使用指南](https://github.com/xijuangu/NotchBase/blob/v1.7.0/docs/USAGE.md) · [安装共享模块](docs/INSTALL-MODULES.md)

下载版适用于 macOS 14 及以上的 Apple Silicon Mac，采用临时签名，未经 Apple 公证。[安装与校验](docs/USAGE.md#安装与升级)

## 三页，六张卡片

以下是 **1.9.3 源码版** 的初始布局。想体验这三页和退出恢复，可以[在 Mac 上从源码构建](#安装与构建)。v1.7.0 下载版首次打开时显示 CPU 与内存、文件中转两张卡片。

<p align="center">
  <img src="docs/notchbase-default.png" width="32%" align="top" alt="第 1 页显示 CPU 与内存、文件中转和文字暂存">
  <img src="docs/notchbase-modules.png" width="32%" align="top" alt="第 2 页显示专注计时和常用入口，图中为示例项目和应用">
  <img src="docs/notchbase-calendar.png" width="32%" align="top" alt="第 3 页显示月历，点连接日程即可管理系统日程">
</p>

| 页面 | 可以做什么 |
| --- | --- |
| 第 1 页 | 看一眼 [CPU 与内存](docs/USAGE.md#cpu-与内存)，在应用之间[中转文件](docs/USAGE.md#文件中转)，[暂存文字](docs/EXTRAS.md#文字暂存)供稍后复制。 |
| 第 2 页 | 直接调整[专注和休息时长](docs/EXTRAS.md#专注计时)。把项目目录加到[常用入口](docs/EXTRAS.md#常用入口)，用 iTerm2 或 macOS 终端打开。 |
| 第 3 页 | 浏览[月历](docs/EXTRAS.md#日历日程)。连接系统日历后，选一天就能添加、修改或删除日程。 |

**退出后接着用。** 文件中转记住路径，原件留在原处。文字暂存保留已加入列表的原文。两份列表默认以明文保存在这台 Mac 上，你可以在各自的模块设置中[单独关闭恢复](docs/USAGE.md#重启后保留什么)。

## 第一次打开

1. 将鼠标移到屏幕顶部中央。看到刘海两侧的提示后点一下，面板就会展开。没有刘海的屏幕会直接展开面板。
2. 从访达拖入一个文件，看到「松开」后放手。切换到目标应用，再从卡片上拖出文件名。多份文件可以按住「拖出全部」一起带走。
3. 点顶部圆点或用触控板左右轻扫翻页。想让面板留在屏幕上，点图钉。再点一次就能取消固定。
4. 点齿轮打开「模块与页面」。用开关选择卡片，点页码换页，点「…」排序或移除。每个模块都有自己的设置。点页标题旁的「预览」看看效果。

<p align="center">
  <img src="docs/notchbase-settings.png" width="760" alt="模块与页面设置，六个模块按所在页分组，每页可以单独预览">
</p>

面板上点右键，或在设置窗口按 **⌘K**，可以直接添加文件、开始计时、打开常用入口。使用多台显示器时，可让面板[跟随鼠标或留在指定屏幕](docs/DISPLAYS.md)。

[查看全部操作](docs/USAGE.md) · [调整模块设置](docs/EXTRAS.md) · [了解每个模块会保留什么](docs/USAGE.md#重启后保留什么)

## 怎样安装别人分享的模块

从 v1.7.0 起，**双击 `.notchmodule` 文件就能预览和安装**。试试下载包里 `SharedCards` 文件夹中的世界时钟。

1. 双击 `WorldClock.notchmodule`，或拖到「设置 → 模块与页面」的列表里。
2. 核对分享者和卡片内容，点「安装并启用」，再点「查看卡片」。现在就能同时查看上海、伦敦和纽约的时间。
3. 想分享给朋友，点卡片所在行的「… → 查看与导出… → 导出副本…」。

<p align="center">
  <img src="docs/shared-cards.png" width="410" alt="可导入的世界时钟、Markdown 速记和 NotchBase 手册">
</p>

[下载示例](Examples/SharedCards) · [安装、更新和移除](docs/INSTALL-MODULES.md) · [自己做一张卡片](docs/INSTALL-MODULES.md#自己写一张卡片) · [安装 Swift 源码模块](docs/INSTALL-MODULES.md#安装-swift-源码)

## 性能与自定义

面板按需显示当前页，收起后释放窗口。CPU 卡片和紧凑指示都隐藏时，监控暂停采样。日历按月读取，在同一个月内选日期可以直接查看当天的安排。[性能测试与结果](docs/RELEASING.md#性能基线)

要把自己的工具放到刘海上，可以用 [SwiftUI 模块开发指南](docs/MODULES.md)和[独立 SDK](SDK/Package.swift)接入卡片、设置、拖放和快捷操作。[字符统计](Examples/SelectionCard/Sources/SelectionCard/SelectionCard.swift)展示了怎样从拖入的文字生成结果。

## 安装与构建

使用下载版请看[安装与升级指南](docs/USAGE.md#安装与升级)。要运行当前源码，请在 Mac 上准备 Swift 6、macOS SDK、Git 和 Python 3。首次构建会获取指定版本的 DynamicNotchKit。

```bash
git clone https://github.com/xijuangu/NotchBase.git
cd NotchBase
./scripts/build_app.sh
open build/NotchBase.app --args --settings
```

构建结果在 `build/NotchBase.app`。打开前请先退出运行中的 NotchBase。标准版和[含个人模块的构建](docs/INSTALL-MODULES.md#安装-swift-源码)共用本机设置。

[架构](docs/ARCHITECTURE.md) · [测试与发布](docs/RELEASING.md) · [更新记录](CHANGELOG.md) · [路线图](docs/ROADMAP.md) · [反馈问题](https://github.com/xijuangu/NotchBase/issues)

© 2026 xijuangu · [Apache License 2.0](LICENSE) · [署名](NOTICE) · [第三方许可](THIRD_PARTY_NOTICES.txt)
