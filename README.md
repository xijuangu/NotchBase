# NotchBase

**屏幕顶端，留给随手要用的东西。**

把鼠标移到屏幕顶部，看看电脑负载，开一轮计时，或在项目目录里打开终端。移开鼠标，面板自动收起。

NotchBase 是一款高性能、可自定义的 macOS 和 Windows 顶部面板。你可以只留一张卡片，也可以把常用工具分成几页，导入朋友分享的模块，或用 SDK 做一张属于自己的卡片。

| 下载 2.2.0 标准版 | 适用设备 | 安装说明 |
| --- | --- | --- |
| [**macOS ZIP**](https://github.com/xijuangu/NotchBase/releases/download/v2.2.0/NotchBase-v2.2.0-macOS-arm64-adhoc.zip) · [SHA-256](https://github.com/xijuangu/NotchBase/releases/download/v2.2.0/NotchBase-v2.2.0-macOS-arm64-adhoc.zip.sha256) | Apple Silicon，macOS 14 及以上 | [解压后拖入「应用程序」](docs/USAGE.md#安装与升级)。临时签名，未经 Apple 公证。 |
| [**Windows 安装包**](https://github.com/xijuangu/NotchBase/releases/download/v2.2.0/NotchBase-v2.2.0-Windows-x64-Setup.exe) · [SHA-256](https://github.com/xijuangu/NotchBase/releases/download/v2.2.0/NotchBase-v2.2.0-Windows-x64-Setup.exe.sha256) | Windows 11 x64 | [为当前账户安装](docs/WINDOWS.md#安装与升级)，已包含运行环境。安装包未签名。 |

[**下载模块开发包**](https://github.com/xijuangu/NotchBase/releases/download/v2.2.0/NotchBase-v2.2.0-ModuleKit.zip) · [SHA-256](https://github.com/xijuangu/NotchBase/releases/download/v2.2.0/NotchBase-v2.2.0-ModuleKit.zip.sha256)　包含 Swift 和 C# 示例。安装别人做好的模块，直接用上面的标准版即可。

**从 Windows 2.0.x 升级**　2.2.0 移除了 Windows 版的文件中转和文字暂存。升级前请先保存正在编辑的内容。[了解如何取回旧记录](docs/WINDOWS.md#安装与升级)

[更新记录](CHANGELOG.md) · [Mac 使用指南](docs/USAGE.md) · [Windows 使用指南](docs/WINDOWS.md) · [安装别人分享的模块](docs/INSTALL-MODULES.md)

<p align="center">
  <img src="docs/notchbase-modules.png" width="46%" align="top" alt="Mac 上的专注计时和常用入口，图中为示例项目和应用">
  <img src="docs/windows-modules.png" width="46%" align="top" alt="Windows 的 CPU 与内存、专注计时和常用入口">
</p>
<p align="center"><sub>左图为 macOS 的第二页，右图为 Windows 面板。</sub></p>

## 第一次打开

1. **把鼠标移到屏幕顶部中央。** 带刘海的 Mac 出现紧凑提示后，点一下展开。其他 Mac 屏幕和 Windows 会在短暂停留后展开。Windows 默认隐藏面板，也可以在「面板与交互」打开「常驻灵动岛」。
2. **加一个常用入口。** 在「常用入口」点「添加」或「＋」，选一个项目文件夹。点文件夹可以打开它，点旁边的「…」可以选择在终端中打开。
3. **点图钉保持展开。** 再点一次就能取消固定。右键点面板可以打开快捷操作。分成多页后，点顶部圆点就能翻页。
4. **点齿轮进入「模块与页面」。** 按页整理卡片，用开关启停，点页码换页，用「…」调整顺序或移除。点「预览」查看效果，再点一次结束预览。

## 按自己的习惯安排

| 首次打开 | 随附卡片 |
| --- | --- |
| Windows · 一页 | CPU 与内存、专注计时、常用入口 |
| macOS · 第 1 页 | CPU 与内存、文件中转、文字暂存 |
| macOS · 第 2 页 | 专注计时、常用入口 |
| macOS · 第 3 页 | 日历日程 |

每张随附卡片都能单独设置、停用、移除和重新添加。

**Windows**　在「设置 → 面板与交互」打开常驻灵动岛。可以只看计时，也可以把电脑负载和倒计时并排放在顶部。点任一项进入它所在的页面。[选择显示模块和不透明度](docs/WINDOWS.md#自定义常驻灵动岛) · [查看升级后保留的数据](docs/WINDOWS.md#退出后保留什么)

<p align="center">
  <img src="docs/windows-compact-dual.png" width="208" alt="并排显示 CPU 与内存和专注倒计时">
  &nbsp;&nbsp;&nbsp;
  <img src="docs/windows-compact-clock.png" width="208" alt="常用入口与共享卡片中的上海时间">
</p>

**macOS**　从访达把文件拖到顶部，切到目标应用再拖出。文字也能直接拖入，点一下就能复制。两份列表默认在本机保存文件路径和原文，可按需关闭恢复。[了解暂存方式](docs/USAGE.md#重启后保留什么)

<details>
<summary>查看两端的「模块与页面」设置</summary>

**macOS**

<img src="docs/notchbase-settings.png" width="760" alt="macOS 上的模块分组、排序与预览">

**Windows**

<img src="docs/windows-settings.png" width="760" alt="Windows 上的模块分组、排序与预览">

</details>

## 安装别人分享的模块

有了别人分享的文件，两步就能放到面板上。

1. **双击预览。** 也可以把文件拖到「设置 → 模块与页面」，或点「导入模块」。收到 ZIP 时先解压。
2. **选择页面并安装。** 核对名称和内容，确认安装。通过设置导入后，点「查看模块」就能试用。

| 收到的文件 | 怎么选 |
| --- | --- |
| `.notchmodule` 共享卡片 | 同一份文件适用于两端。试试安装包里的[世界时钟](docs/INSTALL-MODULES.md#先试一张世界时钟)，或自己组合文字、时钟和网页。 |
| `.notchplugin` 原生模块 | 选择对应系统的版本。原生模块会以 NotchBase 的权限运行代码，请核对来源和文件校验值，确认信任后再安装。 |

<details>
<summary>查看两端的原生模块安装预览</summary>

<p align="center">
  <img src="docs/macos-plugin.png" width="46%" align="top" alt="在 Mac 上核对随手计数的版本，并选择放在第 2 页">
  <img src="docs/windows-plugin.png" width="46%" align="top" alt="Windows 上的模块预览，勾选信任来源后可以安装">
</p>
<p align="center"><sub>开发包中的「随手计数」示例。左图为 macOS，右图为 Windows。</sub></p>

</details>

[安装、更新与移除](docs/INSTALL-MODULES.md) · [写一张跨平台卡片](docs/INSTALL-MODULES.md#自己写一张卡片) · [用 SDK 做一个计数器](docs/NATIVE-MODULES.md)

## 性能与扩展

面板按需显示当前页。CPU 卡片和紧凑指示都隐藏时，监控暂停采样。Mac 日历按月读取，同月切换日期直接复用缓存。[性能测试与结果](docs/RELEASING.md#性能基线)

**只编译自己的模块。** 解压[开发包](https://github.com/xijuangu/NotchBase/releases/download/v2.2.0/NotchBase-v2.2.0-ModuleKit.zip)，改一份示例，打包成单个 `.notchplugin` 文件。主程序保持原样，接收者也可以直接在标准版里安装和更新。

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
