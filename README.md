# NotchBase

**屏幕顶端，留给随手要用的东西。**

从几个文件夹挑出附件，先拖到屏幕顶部。打开邮件，再把它们一起拖进去。写到一半想留段原文、开个计时，或在项目目录里打开终端，也只要把鼠标往上一移。移开鼠标，面板自动收起。

NotchBase 是一款高性能、可自定义的 macOS 和 Windows 顶部面板。你可以只留一张卡片，也可以把常用工具分成几页，导入朋友分享的卡片，或编写自己的模块。

| 下载 2.0.1 标准版 | 适用设备 | 安装说明 |
| --- | --- | --- |
| [**macOS ZIP**](https://github.com/xijuangu/NotchBase/releases/download/v2.0.1/NotchBase-v2.0.1-macOS-arm64-adhoc.zip) · [SHA-256](https://github.com/xijuangu/NotchBase/releases/download/v2.0.1/NotchBase-v2.0.1-macOS-arm64-adhoc.zip.sha256) | Apple Silicon，macOS 14 及以上 | [解压后拖入「应用程序」](docs/USAGE.md#安装与升级)。临时签名，未经 Apple 公证。 |
| [**Windows 安装包**](https://github.com/xijuangu/NotchBase/releases/download/v2.0.1/NotchBase-v2.0.1-Windows-x64-Setup.exe) · [SHA-256](https://github.com/xijuangu/NotchBase/releases/download/v2.0.1/NotchBase-v2.0.1-Windows-x64-Setup.exe.sha256) | Windows 11 x64 | [为当前账户安装](docs/WINDOWS.md#安装与升级)，已包含运行环境。安装包未签名。 |

**从 Windows 2.0.0 升级**　如果中转列表提示「旧版路径」，请从原目录重新选择文件。[了解原因和处理步骤](docs/WINDOWS.md#安装与升级)

[更新记录](CHANGELOG.md) · [Mac 使用指南](docs/USAGE.md) · [Windows 使用指南](docs/WINDOWS.md) · [安装共享模块](docs/INSTALL-MODULES.md)

<p align="center">
  <img src="docs/notchbase-modules.png" width="46%" align="top" alt="Mac 上的专注计时和常用入口，图中为示例项目和应用">
  <img src="docs/windows-shelves.png" width="46%" align="top" alt="Windows 上的 CPU 与内存、文件中转和文字暂存，图中为示例文件">
</p>
<p align="center"><sub>左图为 macOS 的第二页，右图为 Windows 的第一页。</sub></p>

## 第一次打开

1. **把鼠标移到屏幕顶部中央。** 带刘海的 Mac 出现紧凑提示后，点一下展开。其他 Mac 屏幕和 Windows 会在短暂停留后展开。Windows 默认隐藏面板，也可以在「面板与交互」打开「常驻灵动岛」。
2. **拖一个文件试试。** 从访达或资源管理器拖到顶部，看到「松开」后放手。切到目标应用，再从文件名拖出。多份文件可以按住「拖出全部」一起带走。
3. **点顶部圆点翻页。** 想让面板留在屏幕上，点图钉。再点一次就能取消固定。右键点面板可以打开快捷操作。
4. **点齿轮进入「模块与页面」。** 按页整理卡片，用开关启停，点页码换页，用「…」调整顺序或移除。点「预览」查看效果，再点一次结束预览。

## 按自己的习惯安排

| 出厂布局 | 卡片 | 用法 |
| --- | --- | --- |
| 第 1 页 | CPU 与内存、文件中转、文字暂存 | 看一眼电脑负载。跨应用拖文件，保存几段原文，点一下即可复制。 |
| 第 2 页 | 专注计时、常用入口 | 直接调整专注和休息的时分秒。把应用、文件和项目目录放在手边，用喜欢的终端打开目录。 |
| 第 3 页 · macOS | 日历日程 | 浏览月历，按需连接系统日历，选一天添加、编辑或删除日程。 |

两端的随附模块都可单独设置、停用、移除和重新添加。Windows 首次打开有两页五张卡片，Mac 有三页六张。Mac 从旧版升级会保留已有布局。

**退出后接着用。** 文件中转保存路径，原件留在原处。文字暂存保留已加入列表的原文。两份列表默认以明文保存在本机，可在各自的模块设置中单独关闭恢复。[Mac 数据说明](docs/USAGE.md#重启后保留什么) · [Windows 数据说明](docs/WINDOWS.md#退出后保留什么)

<details>
<summary>查看两端的「模块与页面」设置</summary>

**macOS**

<img src="docs/notchbase-settings.png" width="760" alt="macOS 上的模块分组、排序与预览">

**Windows**

<img src="docs/windows-settings.png" width="760" alt="Windows 上的模块分组、排序与预览">

</details>

## 安装别人分享的模块

**同一份 `.notchmodule` 文件可以在 Mac 和 Windows 上使用。** 先试试随安装包提供的[世界时钟](Examples/SharedCards/WorldClock.notchmodule)。

1. 在「设置 → 模块与页面」点「导入…」，或把文件拖到设置里的模块列表。拖到屏幕顶部会把它放进「文件中转」。
2. 核对卡片的署名、文字、时区和网址。点「安装并启用」，就能同时查看上海、伦敦和纽约的时间。
3. 需要分享时，从卡片所在行的「… → 查看与导出…」导出副本，发给使用另一平台的朋友。

[示例在哪儿](docs/INSTALL-MODULES.md#先试一张世界时钟) · [更新与移除](docs/INSTALL-MODULES.md#更新分享和移除) · [写一张自己的卡片](docs/INSTALL-MODULES.md#自己写一张卡片)

## 性能与扩展

面板按需显示当前页。CPU 卡片和紧凑指示都隐藏时，监控暂停采样。Mac 日历按月读取，同月切换日期直接复用缓存。[性能测试与结果](docs/RELEASING.md#性能基线)

- **两端分享**　用一份 JSON 组合时钟、文字模板和 HTTPS 链接。参考[共享卡片示例](Examples/SharedCards)。
- **macOS 原生模块**　用 [SwiftUI 和 Swift SDK](docs/MODULES.md) 接入独立设置、拖放和快捷操作。[字符统计](Examples/SelectionCard/Sources/SelectionCard/SelectionCard.swift)展示了怎样处理拖入的文字。
- **Windows 原生模块**　用 [C#、WPF 和 Windows SDK](docs/WINDOWS-MODULES.md) 编写可交互的卡片。[随手计数](windows/Examples/Counter)展示了怎样保存进度和目标。

## 安装与构建

日常使用可直接下载[标准版](https://github.com/xijuangu/NotchBase/releases/latest)。从源码构建时，先克隆仓库，在项目根目录执行对应的命令。运行前请先退出正在使用的版本。

**macOS**　准备 Swift 6、macOS SDK、Git 和 Python 3。首次构建会获取指定版本的 DynamicNotchKit。

```bash
git clone https://github.com/xijuangu/NotchBase.git
cd NotchBase
./scripts/build_app.sh
open build/NotchBase.app --args --settings
```

**Windows 11 x64**　准备 .NET 10 SDK、Git 和 PowerShell。

```powershell
git clone https://github.com/xijuangu/NotchBase.git
cd NotchBase
dotnet run --project windows/NotchBase -c Release
```

[贡献指南](CONTRIBUTING.md) · [架构](docs/ARCHITECTURE.md) · [测试与发布](docs/RELEASING.md) · [路线图](docs/ROADMAP.md) · [反馈问题](https://github.com/xijuangu/NotchBase/issues)

© 2026 xijuangu · [MIT License](LICENSE) · [署名](NOTICE) · [第三方许可](THIRD_PARTY_NOTICES.txt)
