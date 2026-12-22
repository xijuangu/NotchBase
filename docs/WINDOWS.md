# Windows 快速上手

[首页](../README.md) · [安装别人分享的模块](INSTALL-MODULES.md) · [开发 Windows 模块](WINDOWS-MODULES.md)

首次安装后，点击屏幕顶部中央的灵动岛。试试在「常用入口」点「添加」，选择项目文件夹。下次点名称就能打开它，点旁边的「…」可直接在这个目录启动终端。

<p align="center"><img src="windows-modules.png" width="412" alt="Windows 默认面板显示 CPU 与内存、专注计时和常用入口"></p>

## 安装与升级

**沿用现有配置**　从旧版升级会保留常驻、悬停、不透明度和收起延迟。想体验新装时的交互，请打开「常驻灵动岛」，将「灵动岛不透明度」设为 70%，关闭「悬停展开」，把「收起延迟」设为 0.25 秒。

**从 2.0.0 或 2.0.1 升级**　Windows 2.2.0 移除了文件中转和文字暂存。升级前，请先保存正在编辑的内容。若关闭了退出恢复，先将需要的文字和文件路径另存，再从托盘退出。已保存的[旧版记录可以从通用设置取回](#退出后保留什么)。原来的默认布局会合为一页，自定义分页和顺序继续保留。

1. 从 [v2.5.0 发布页](https://github.com/xijuangu/NotchBase/releases/tag/v2.5.0) 下载 [Windows 11 x64 安装包](https://github.com/xijuangu/NotchBase/releases/download/v2.5.0/NotchBase-v2.5.0-Windows-x64-Setup.exe) 和 [SHA-256 校验文件](https://github.com/xijuangu/NotchBase/releases/download/v2.5.0/NotchBase-v2.5.0-Windows-x64-Setup.exe.sha256)。
2. 核对下载内容后运行安装包。安装范围为当前账户，默认目录是 `%LOCALAPPDATA%\Programs\NotchBase`。安装包已包含运行所需的 .NET。
3. 点「完成」打开 NotchBase，也可以从开始菜单搜索 **NotchBase**。想登录时自动打开，请在「设置 → 通用」打开「登录时启动」。

此版本的安装包**未签名**，Windows 可能显示发布者或 [SmartScreen 提醒](https://learn.microsoft.com/zh-cn/windows/security/operating-system-security/virus-and-threat-protection/microsoft-defender-smartscreen/)。请从项目发布页下载，并按下面的方法核对文件。

<details>
<summary>用 PowerShell 校验下载</summary>

让安装包和校验文件保持原名，放在同一个文件夹。在该目录打开 PowerShell，用 [Get-FileHash](https://learn.microsoft.com/zh-cn/powershell/module/microsoft.powershell.utility/get-filehash) 比较校验值。

```powershell
$file = 'NotchBase-v2.5.0-Windows-x64-Setup.exe'
$expected = ((Get-Content -LiteralPath "$file.sha256" -Raw) -split '\s+')[0]
(Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash -eq $expected
```

显示 `True` 表示安装包与发布页的校验值一致。显示 `False` 时请重新下载同一版本的两个文件，再次校验。

</details>

## 打开面板与退出

- **点击展开**　首次安装默认常驻。鼠标移到灵动岛上时，它会变为完全不透明，方便看清数据。点击展开面板。移出面板 0.25 秒后开始收起，点图钉可保持展开，再点一次取消固定。
- **翻页**　有多页时，点顶部圆点切换页面，或在面板上滚动鼠标滚轮。内容较长时，滚轮用于上下查看，按住 **Shift** 再滚动即可翻页。
- **改变打开方式**　在「设置 → 面板与交互」开启「悬停展开」，即可将鼠标移到屏幕顶部中央自动展开。想让顶部平时保持空白，可再关闭「常驻灵动岛」。两个开关都关时，可从任务栏打开面板。
- **找到任务栏图标**　看任务栏右侧时钟附近，或点向上的小箭头展开隐藏图标。左键点 NotchBase 图标可展开或收起面板，右键打开快捷操作菜单。
- **退出应用**　关闭设置窗口后仍可从屏幕顶部打开面板。要完全退出，在托盘菜单选择退出，或在设置窗口按 **Ctrl+Q**。

## 自定义常驻灵动岛

在「设置 → 面板与交互」开启「常驻灵动岛」后，用「显示的模块」选择内容。点击一项摘要，面板会自动翻到对应页，并滚到那张卡片。自动显示的 CPU 与内存、倒计时也可以直接点。

- **自动**　平时显示 CPU 与内存。开始计时后，显示当前阶段和剩余时间。
- **固定一项**　选一个已启用的模块，第二项保留「仅显示第一项」。例如，固定「专注计时」后，准备开始的时长也能一直看见。
- **并排两项**　在第二个菜单选另一个模块。比如左侧显示 CPU 与内存，右侧显示倒计时。在左侧菜单选右侧正在显示的模块可以交换位置。选回「自动」即可恢复默认方式。

<p align="center">
  <img src="windows-compact-dual.png" width="208" alt="并排显示 CPU 与内存和专注倒计时">
  &nbsp;&nbsp;&nbsp;
  <img src="windows-compact-clock.png" width="208" alt="常用入口与共享卡片中的上海时间">
</p>

灵动岛显示共享卡片里的第一个时钟。文字和链接卡片显示名称。原生模块可以显示杯数、剩余时间等实时状态，尚未提供状态时显示模块名称。停用其中一项时，另一项单独显示。两项都不可用时显示 NotchBase，点击可按平常的方式打开面板。重新启用后恢复之前的选择。

拖动「灵动岛不透明度」可实时预览，范围为 20% 到 100%，默认 70%。选择点击展开时，鼠标悬停在灵动岛上会让它完全不透明，移开后恢复设定值。展开后的面板始终完全不透明。

<p align="center">
  <img src="windows-compact.png" width="150" alt="常驻灵动岛显示 CPU 与内存占用">
  &nbsp;&nbsp;&nbsp;
  <img src="windows-compact-timer.png" width="150" alt="计时开始后显示剩余时长">
</p>

<details>
<summary>查看并排显示和不透明度设置</summary>

<img src="windows-interaction.png" width="750" alt="灵动岛同时显示 CPU 与内存、专注计时，不透明度为 70%">

</details>

## 三个随附模块

第一次打开时，三个模块在同一页。

| 模块 | 试试看 |
| --- | --- |
| CPU 与内存 | 查看处理器负载和内存用量，按需要调整刷新间隔和各核心显示。 |
| 专注计时 | 选择专注或休息，直接调时、分、秒。暂停或结束后点重置，回到本轮的类型和完整时长。 |
| 常用入口 | 添加应用、文件或项目目录。可在模块设置里选择每页显示 1 至 10 项。 |

要在项目目录打开终端，请在文件夹入口旁点「…」，选择「在终端中打开」。「常用入口设置 → 首选终端」默认优先使用 Windows Terminal，找不到时使用 PowerShell。也可手动选用 Windows Terminal、PowerShell 或命令提示符。

## 整理页面与添加卡片

点齿轮打开「模块与页面」。在设置窗口按 **Ctrl+K**，选择「常用入口」可直接打开前 6 项。想精简菜单，可在「常用入口设置」关闭「在『快捷操作』中显示前 6 个入口」。

- **调整页面**　点右上角的页数选择 1 至 6 页。点模块旁的页码换页，点「…」调整顺序。点页标题或「预览」，再点一次或按 **Esc** 结束预览。
- **管理模块**　点模块旁的齿轮打开独立设置。关闭开关可暂停使用。点「… → 移除模块」后，随附模块可从「已移除」重新添加。
- **核对版本和恢复结果**　点已安装原生模块旁的「… → 来源与版本」查看最近一次正常加载。若更新出错，可点「复制诊断」把结果交给作者。
- **安装原生模块**　在「模块与页面」按 Ctrl+O，或双击适用于 Windows 的 `.notchplugin` 文件。核对来源、版本和校验值，选择页面，勾选信任后再安装。点「安装并启用」，再点「查看模块」试用。[查看更新、移除和安全模式](INSTALL-MODULES.md)
- **试用世界时钟**　把 `%LOCALAPPDATA%\Programs\NotchBase\SharedCards` 粘贴到资源管理器地址栏，找到 `WorldClock.notchmodule`。把它拖到「模块与页面」预览，核对内容后确认安装。
- **分享卡片**　macOS 和 Windows 都能打开同一份 [`.notchmodule` 文件](INSTALL-MODULES.md)。在共享卡片旁点「… → 查看与导出」即可导出副本。需要自定义交互时，可[开发 Windows 模块](WINDOWS-MODULES.md)。

<p align="center"><img src="windows-settings.png" width="750" alt="在设置中管理三个随附模块"></p>

## 使用模块的快捷操作和拖放

右键点击面板，或在设置窗口按 **Ctrl+K**，从模块名称下面选择操作。停用模块后，它的操作会一起收起。

支持接收文件或文字的原生模块可以直接处理拖入的内容。展开面板，找到目标卡片，把本地文件、文件夹或选中的文字拖到卡片上，看到高亮后松手。只有这张卡片会接收内容。取消时移到面板外再松手，或按 **Esc**。投放使用复制，文件原件留在原处。

<p align="center"><img src="validation-2.5/windows-module-drop-hover.png" width="412" alt="拖到投放计数时只有上方卡片高亮，下方卡片保持原状"></p>

上图中的「投放计数」来自[开发包示例](../SDK/README.md#试用其他示例)。拖到它上方时，背景会变成深绿色。下方卡片保留原来的内容。

一次最多可以拖入 128 个本地项目，或一段按 UTF-8 计算不超过 64 KiB 的纯文字。遇到「未接收」，可先试一个普通本地文件。若要安装模块，请把安装文件拖到设置中的「模块与页面」。

## 退出后保留什么

配置、常用入口、已安装的共享卡片和原生模块保存在 `%LOCALAPPDATA%\NotchBase`。计时器保留两种默认时长，当前计时随退出结束。

**取回旧版暂存**　如果本机有旧记录，请到「设置 → 通用 → 旧版暂存」点「打开文件夹」。用记事本打开 `text-shelf.json` 取回文字，打开 `file-shelf.json` 查看路径。文件原件留在原来的位置。来自 2.0.0 的长路径可能不完整，请在原目录核对文件名和内容。

**卸载**时在 Windows「设置 → 应用 → 已安装的应用」找到 NotchBase。卸载程序询问是否清理个人数据时，选择「否」可在重装后继续使用。

## 常见问题

- **看到设置损坏的提示**　可在数据目录的 `settings.recovered.json` 查看原设置。
- **提示其他会话已更新设置**　请关闭其他会话中的 NotchBase，重新打开应用读取最新设置。
- **悬停时只看到小岛**　点击即可展开。希望悬停就打开时，在「面板与交互」开启「悬停展开」。全屏应用会暂时隐藏灵动岛，退出全屏后恢复。
- **双击模块后出现应用选择**　选择 NotchBase 作为打开方式，也可以在「模块与页面」点「导入模块」选择文件。
