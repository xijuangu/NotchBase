# NotchBase

**你的屏幕顶部，由你定义。**

把常用工具放在屏幕顶部。安装别人分享的模块，或告诉 AI 你的想法，做一个只属于自己的工具。

**macOS 与 Windows 原生支持 · 轻量常驻 · 免费开源**

[官网](https://xijuangu.github.io/NotchBase/) · [下载](#下载) · [第一次打开](#第一次打开) · [AI 额度](#ai-额度) · [安装模块](#安装别人分享的模块) · [让 AI 写一个模块](#让-ai-写一个模块) · [更新记录](CHANGELOG.md)

https://github.com/user-attachments/assets/4c5cb768-31f2-4884-9eb7-26a3e8306104

<p align="center">
  <strong>《潮汐》 · 58 秒</strong>　<a href="https://xijuangu.github.io/NotchBase/#film">按章节观看</a>　·　<a href="https://github.com/xijuangu/NotchBase/releases/tag/media-tide">15 秒短片、4K 原片与封面</a>
</p>

### [亲手做出影片里的取色板](https://xijuangu.github.io/NotchBase/#palette)

邀请函上的橙色来自《潮汐》的落日。把演示图放进取色板，点一下就能复制它。试着把五色改成三色，或把 HEX 换成 RGB、CSS 变量。

[**下载完整示例源码**](https://github.com/xijuangu/NotchBase/releases/download/media-tide/NotchBase-Tide-Palette.zip) · [演示原图](https://github.com/xijuangu/NotchBase/releases/download/media-tide/Tide.png) · [浏览源码](Examples/Palette/) · [让 AI 从零开发](https://xijuangu.github.io/NotchBase/#ai) · [改两行，打包安装](https://xijuangu.github.io/NotchBase/#remix)

源码包里有影片的 Mac 原版、macOS 和 Windows 练习版、插画与开发工具。取色板是独立模块，用标准版就能安装。

## 下载

| 下载 2.10.1 标准版 | 适用设备 | 安装说明 |
| --- | --- | --- |
| [**macOS ZIP**](https://github.com/xijuangu/NotchBase/releases/download/v2.10.1/NotchBase-v2.10.1-macOS-arm64-adhoc.zip) · [SHA-256](https://github.com/xijuangu/NotchBase/releases/download/v2.10.1/NotchBase-v2.10.1-macOS-arm64-adhoc.zip.sha256) | Apple Silicon，macOS 14 及以上 | [解压后将 NotchBase 拖入「应用程序」](docs/USAGE.md#安装与升级)。 |
| [**Windows 安装包**](https://github.com/xijuangu/NotchBase/releases/download/v2.10.1/NotchBase-v2.10.1-Windows-x64-Setup.exe) · [SHA-256](https://github.com/xijuangu/NotchBase/releases/download/v2.10.1/NotchBase-v2.10.1-Windows-x64-Setup.exe.sha256) | Windows 11 x64 | [运行安装包](docs/WINDOWS.md#安装与升级)，点「完成」打开 NotchBase。 |

[**下载模块开发包 · 2.10.1**](https://github.com/xijuangu/NotchBase/releases/download/v2.10.1/NotchBase-v2.10.1-ModuleKit.zip) · [SHA-256](https://github.com/xijuangu/NotchBase/releases/download/v2.10.1/NotchBase-v2.10.1-ModuleKit.zip.sha256)　日常使用和安装模块只需标准版。开发包包含双端 SDK、预览工具、示例和 AI 助手指引。

**[AI 额度独立包](docs/AI-QUOTA.md#使用独立包)**　[Mac 版](https://github.com/xijuangu/NotchBase/releases/download/v2.10.1/NotchBase-AIQuota-v1.2.0-macOS-arm64.notchplugin) · [SHA-256](https://github.com/xijuangu/NotchBase/releases/download/v2.10.1/NotchBase-AIQuota-v1.2.0-macOS-arm64.notchplugin.sha256)　[Windows 版](https://github.com/xijuangu/NotchBase/releases/download/v2.10.1/NotchBase-AIQuota-v1.2.0-Windows-x64.notchplugin) · [SHA-256](https://github.com/xijuangu/NotchBase/releases/download/v2.10.1/NotchBase-AIQuota-v1.2.0-Windows-x64.notchplugin.sha256)。2.10.1 标准版已随附 AI 额度 1.2.0。升级后可在「模块与页面」中启用。

**升级会保留原有配置。** 从 Windows 2.0.x 升级时，请先保存手头的内容。[旧版暂存记录可在通用设置中取回](docs/WINDOWS.md#退出后保留什么)。

## 第一次打开

[跟着实图设置面板](https://xijuangu.github.io/NotchBase/#start)，试着让倒计时在面板收起后继续显示。

- **Mac**　将鼠标移到屏幕顶部中央，点击紧凑提示中的图标。提示会出现在刘海两侧，或浮在外接屏的菜单栏下方。[Mac 使用指南](docs/USAGE.md)
- **Windows**　把鼠标移到屏幕顶边中央，停留 0.4 秒展开。新装默认开启鼠标穿透，灵动岛会在鼠标经过时淡出，可以直接点按或拖动下方的浏览器标签页。[Windows 使用指南](docs/WINDOWS.md)

**离开电脑，也能找回刚刚错过的提醒。** 专注结束时，顶部会显示本轮时长。Mac 点提醒就能回到计时卡片。Windows 开启鼠标穿透时，在提醒显示期间按平时的方式展开面板即可。解锁或亮屏后，离开期间的新结果会合成一条摘要。打开面板，点铃铛就能回看本次运行最近的 50 条结果。

<p align="center">
  <img src="docs/validation-2.9/mac-timer.png" width="43%" align="top" alt="Mac 刘海下方显示专注结束和本轮 25 分钟">
  <img src="docs/validation-2.9/mac-recent.png" width="52%" align="top" alt="面板铃铛列出已读和未读的构建结果">
</p>

想给自己的工具加上这个体验，可以试试开发包里的[传输助手](docs/NATIVE-MODULES.md#紧凑通知)。模拟一次下载，打开「传输设置」，选择完成时是否显示文件大小。再把面板宽度上限从「标准」调到「宽敞」，让卡片多显示一列剩余时间。

<p align="center">
  <img src="docs/validation-2.8/mac-after.png" width="46%" align="top" alt="Mac 第 2 页显示专注计时、常用入口和 AI 额度">
  <img src="docs/windows-modules.png" width="46%" align="top" alt="Windows 面板展开后显示 CPU 与内存、专注计时、常用入口和 AI 额度">
</p>
<p align="center"><sub>首次安装后的布局。左侧是 Mac 的第 2 页，右侧是 Windows 的第 1 页。</sub></p>

**点哪个，就看哪个。** 在 Mac 或关闭鼠标穿透的 Windows 上，点 CPU 图标看各个核心的负载，点倒计时回到计时卡片。即使模块在另一页的下方，面板也会自动翻页并滚到它的位置。你自己安装的原生模块也能放在这里。

先在「常用入口」添加一个项目文件夹。点击名称打开文件夹，点击旁边的「…」可在首选终端里打开它。再试试右键点击面板，从「快捷操作」打开常用工具。

**想同时看几个项目？** 在「面板与交互」把「面板宽度上限」调到「宽敞」。空间足够时，常用入口和多个 AI 账户会排成两列。Mac 上的月历和当天日程也能并排查看。

想让面板多留一会儿，点击图钉固定，再点一次取消固定。点击齿轮进入「模块与页面」，用开关启停模块，点页码换页，用「…」调整顺序或移除。点击「预览」查看布局，再点一次结束预览。

## AI 额度

**还剩多少，什么时候恢复？** 在「AI 额度」点「添加账户」。选一个放在顶部，展开看全部。Kimi Coding Plan 和 Codex 按各自的时间窗口显示剩余比例与重置时间，DeepSeek 按币种显示余额。你也可以接入自己的 HTTPS 接口。

<p align="center">
  <img src="docs/validation-2.8/mac-card.png" width="46%" align="top" alt="AI 额度卡片示例，分别显示 Kimi 的 5 小时和月度额度、DeepSeek 余额、Codex 用量与自定义接口">
  <img src="docs/validation-2.8/windows-card.png" width="46%" align="top" alt="Windows 版示例，查看 Kimi 剩余用量和 DeepSeek 的人民币、美元余额">
</p>

给工作账户设一个 20% 的提醒。余量降到 20% 时，顶部会提示一次，恢复后再提示一次。默认每 15 分钟刷新一次。需要跟踪短时间内的用量变化，可以在「管理账户」里选 15 秒或 30 秒。偶尔看一眼，选手动刷新即可。

[**连接第一个账户**](docs/AI-QUOTA.md) · [试用无需密钥的示例](docs/AI-QUOTA.md#接入自己的接口) · [查看数据来源](docs/AI-QUOTA-SOURCES.md)

## 按自己的习惯安排

| 新装时的布局 | 随附模块 | 可以试试 |
| --- | --- | --- |
| Windows · 一页 | CPU 与内存、专注计时、常用入口、AI 额度 | 把负载和倒计时并排放在灵动岛上。想专心工作，可设一个快捷键随时展开或收起。 |
| Mac · 第 1 页 | CPU 与内存、文件中转、文字暂存 | 从访达把几份文件拖到屏幕顶部，切到聊天窗口后一起拖出。 |
| Mac · 第 2 页 | 专注计时、常用入口、AI 额度 | 直接在面板上调时、分、秒。计时结束后，可按本轮时长再来一次。 |
| Mac · 第 3 页 | 日历日程 | 浏览月历，按需连接系统日历，添加日程或调整时间。 |

**只看自己关心的内容。** 两端都支持 1 到 6 页、多显示器和独立模块设置。Windows 可在「面板与交互」选择[灵动岛显示的模块、调整不透明度或恢复点击摘要跳转](docs/WINDOWS.md#自定义常驻灵动岛)。Mac 可[常驻紧凑提示并自选左右两侧的模块](docs/USAGE.md#紧凑提示)，也能[分别设置是否恢复文件路径和暂存文字](docs/USAGE.md#重启后保留什么)。

<p align="center">
  <img src="docs/windows-compact-dual.png" width="208" alt="灵动岛并排显示电脑负载和专注倒计时">
  &nbsp;&nbsp;&nbsp;
  <img src="docs/windows-compact-clock.png" width="208" alt="常用入口与世界时钟并排显示">
</p>

**把性能用在看得见的地方。** 两端分别使用 SwiftUI 和 WPF。CPU 与内存模块在面板和紧凑区域都不可见时暂停采样。Mac 日历按月读取，同月切换日期直接复用结果。[查看双端实测结果和测量条件](docs/VALIDATION-2.6.md)

<details>
<summary>查看两端的「模块与页面」设置</summary>

**macOS**

<img src="docs/notchbase-settings.png" width="760" alt="macOS 上的模块分组、排序与预览">

**Windows**

<img src="docs/windows-settings.png" width="760" alt="Windows 上的模块分组、排序与预览">

</details>

## 安装别人分享的模块

[在官网选三个城市，下载世界时钟](https://xijuangu.github.io/NotchBase/#install)，也可以用安装包里[随附的示例](docs/INSTALL-MODULES.md#先试一张世界时钟)。把 `.notchmodule` 文件拖进「设置 → 模块与页面」，核对城市，点击「安装并启用」。点「查看模块」就能看到三个城市的当地时间。

收到别人分享的文件，也可以双击预览，或在设置中点击「导入模块」。收到 ZIP 时先解压。新版原生模块会列出所需的 NotchBase 版本和提供的功能，例如快捷操作、接收文件或文字。

| 文件 | 适合做什么 | 安装前看什么 |
| --- | --- | --- |
| `.notchmodule` 共享卡片 | 组合时钟、文字模板和网页链接。一份文件可在两端使用。 | 核对预览中的文字、时区和网址。 |
| `.notchplugin` 原生模块 | 有按钮、状态和独立设置的交互工具。按平台单独打包。 | 选对系统与架构，在「来源与校验」核对文件 SHA-256。模块会在 NotchBase 内运行，拥有和应用相同的权限，请只安装信任的代码。 |

<details>
<summary>查看两端的原生模块安装预览</summary>

<p align="center">
  <img src="docs/macos-plugin.png" width="46%" align="top" alt="在 Mac 上核对随手计数的版本，并选择放在第 2 页">
  <img src="docs/windows-plugin.png" width="46%" align="top" alt="Windows 上的模块预览，勾选信任来源后可以安装">
</p>
<p align="center"><sub>开发包中的「随手计数」示例。左图为 macOS，右图为 Windows。</sub></p>

</details>

在 Windows 上，右键点击面板就能找到已启用模块提供的快捷操作。想把文件或选中的文字交给某个模块，直接拖到展开面板中的[目标卡片](docs/WINDOWS.md#使用模块的快捷操作和拖放)，看到高亮再松手。

[安装、更新与移除](docs/INSTALL-MODULES.md) · [写一张跨平台卡片](docs/INSTALL-MODULES.md#自己写一张卡片) · [用 SDK 做一个计数器](docs/NATIVE-MODULES.md)

## 让 AI 写一个模块

[在官网定制提示词](https://xijuangu.github.io/NotchBase/#module-ai)，或复制下面的例子。先解压[模块开发包](#下载)，用能读写文件、运行构建命令的 AI 助手打开这个目录。把平台和需求换成自己的，告诉它**平时看什么、什么时候提醒、空间变小时保留什么**。

```text
请读开发包的 VERSION、README.md 和 skills/notchbase-module-dev/SKILL.md，为【Windows 11 x64】独立制作【喝水计数器，点击加一，重启后保留杯数】。
平时在顶部显示杯数。在卡片里放一个可打开模块设置的按钮，让我能调整每日目标。首次达标时发一条结果提醒，静音时卡片仍显示已达标。
只使用公开 SDK 和平台接口。明确区分进度和结果提醒，由 NotchBase 负责未读、提示音、返回摘要和跳转。
理想内容宽度 480，窄时保留杯数、目标和加一按钮，宽时多显示一条进度条。
参考技能目录中的 references/authoring.md、notices.md、layout.md 和平台的 Examples/Transfer，核对公开 API、能力声明和最低版本。
先编译检查并说明数据用途，等我同意再运行预览和测试。验证跨过目标只提醒一次、宽度变化和重启恢复。交付源码、.notchplugin、SHA-256、安装说明，标出实际结果与待验项。
```

用 Mac 时，平台填「macOS 14 或更高版本，Apple 芯片」。想把一个想法做成两端版本时，分别构建和测试。更多[提示词和可运行练习](SDK/README.md#让编程助手帮忙)。如果只需要时钟、文字或链接，可以让 AI 参照[共享卡片格式](docs/INSTALL-MODULES.md#自己写一张卡片)直接生成 `.notchmodule`。收到文件后，先检查内容和来源，再决定是否安装。

## 自己开发模块

**想做一张能记住进度的卡片？** 两端的开发包都附有[分组清单](SDK/README.md#试用分组清单)。把六行文字拖入卡片，试试翻页、勾选、退出重开和完成提醒。再让 AI 按你的习惯调整它。

下载[模块开发包](https://github.com/xijuangu/NotchBase/releases/download/v2.10.1/NotchBase-v2.10.1-ModuleKit.zip)，[跟着分步命令做一个喝水计数器](https://xijuangu.github.io/NotchBase/#example)，再试试[保留计数的升级练习](SDK/README.md#安装重启升级)。**只需编译自己的模块**，主程序沿用标准版。先在独立窗口试用，满意后把生成的 `.notchplugin` 和校验值发给同平台的朋友。

**从一张你已经在用的卡片开始。** Mac 的 7 个随附模块和 Windows 的 4 个随附模块都用同一套公开 SDK。想把「专注计时」改成自己的番茄钟？复制[对应平台的计时器项目](docs/SDK-PARITY.md#试做一个自己的计时器)，换个名字、标识与存储键，修改常用时长，打包后就能和原版并排试用。

**做一张会报进度、能自动重排的卡片。** 打开[传输助手](SDK/README.md#试用传输助手)，从 68% 推进到 90%，再点完成。平时显示进度，完成时单独提醒。把「面板宽度上限」从标准调到宽敞，卡片会多显示下载速度和剩余时间。

[选接口与填清单](SDK/skills/notchbase-module-dev/references/authoring.md) · [发送、更新与取消通知](SDK/skills/notchbase-module-dev/references/notices.md) · [控制卡片和紧凑内容的尺寸](SDK/skills/notchbase-module-dev/references/layout.md)

想让模块处理拖入的文件或文字，可以从[投放计数](SDK/README.md#试用其他示例)开始。想做倒计时，可以参考[轻计时](docs/NATIVE-MODULES.md#按需求选示例)。想把构建进度、可用额度或服务状态放在顶部，可以先把你的工具输出成[一份本地 JSON](docs/NATIVE-MODULES.md#本地状态的数据约定)，在「本地状态」里选中它。这些示例放在开发包里，按需安装。

<p align="center">
  <img src="docs/macos-examples.png" width="46%" align="top" alt="Mac 上用喝水计数记录今天的第 4 杯水，下方是轻计时">
  <img src="docs/windows-local-quota.png" width="46%" align="top" alt="Windows 上的本地状态从示例文件读出剩余额度 36% 和下次重置时间">
</p>
<p align="center"><sub>左侧是 Mac 上的喝水计数与轻计时，右侧是 Windows 上的本地状态。三个示例都可在两端分别打包。</sub></p>

- **两端分享**　用一份 JSON 组合时钟、文字模板和 HTTPS 链接。参考[共享卡片示例](Examples/SharedCards)。
- **macOS 原生模块**　用 [SwiftUI 和 Swift SDK](docs/MODULES.md) 接入独立设置、拖放和快捷操作。[字符统计](Examples/SelectionCard/Sources/SelectionCard/SelectionCard.swift)展示了怎样处理拖入的文字。
- **Windows 原生模块**　用 [C#、WPF 和 NotchBase SDK](docs/WINDOWS-MODULES.md) 编写可交互的卡片。[随手计数](windows/Examples/Counter)展示了怎样保存进度和目标。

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
