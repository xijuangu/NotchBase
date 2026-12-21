# Windows 快速上手

[首页](../README.md) · [安装共享卡片](INSTALL-MODULES.md) · [开发 Windows 模块](WINDOWS-MODULES.md)

把几份文件从资源管理器拖到屏幕顶部中央，看到「松开，暂存文件」后放手。切到邮件窗口，再展开 NotchBase，把文件拖进邮件即可添加附件。

<p align="center">
  <img src="windows-shelves.png" width="45%" align="top" alt="第一页显示 CPU 与内存、文件中转和文字暂存">
  <img src="windows-modules.png" width="45%" align="top" alt="第二页可以调整计时、添加常用入口">
</p>

## 安装与升级

**从 2.0.0 升级**　先保存正在编辑的文字，从托盘退出应用，再运行新版安装包。现有布局、开关和暂存列表会保留。

2.0.0 可能截短拖入的长路径，碰巧有同名文件时会传错原件。新版会标出需要确认的旧记录。看到「旧版路径，请重新选择原件」时，请到原目录找到想传的文件，重新拖入，或点「＋」选择。核对后移出多余的旧记录，再使用「拖出全部」。移出记录会保留磁盘上的原件。

1. 从 [v2.0.1 发布页](https://github.com/xijuangu/NotchBase/releases/tag/v2.0.1) 下载 [Windows 11 x64 安装包](https://github.com/xijuangu/NotchBase/releases/download/v2.0.1/NotchBase-v2.0.1-Windows-x64-Setup.exe) 和 [SHA-256 校验文件](https://github.com/xijuangu/NotchBase/releases/download/v2.0.1/NotchBase-v2.0.1-Windows-x64-Setup.exe.sha256)。
2. 核对下载内容后运行安装包。安装范围为当前账户，默认目录是 `%LOCALAPPDATA%\Programs\NotchBase`。安装包已包含运行所需的 .NET。
3. 点「完成」打开 NotchBase，也可以从开始菜单搜索 **NotchBase**。想登录时自动打开，请在「设置 → 通用」打开「登录时启动」。

此版本的安装包**未签名**，Windows 可能显示发布者或 [SmartScreen 提醒](https://learn.microsoft.com/zh-cn/windows/security/operating-system-security/virus-and-threat-protection/microsoft-defender-smartscreen/)。请从项目发布页下载，并按下面的方法核对文件。

<details>
<summary>用 PowerShell 校验下载</summary>

让安装包和校验文件保持原名，放在同一个文件夹。在该目录打开 PowerShell，用 [Get-FileHash](https://learn.microsoft.com/zh-cn/powershell/module/microsoft.powershell.utility/get-filehash) 比较校验值。

```powershell
$file = 'NotchBase-v2.0.1-Windows-x64-Setup.exe'
$expected = ((Get-Content -LiteralPath "$file.sha256" -Raw) -split '\s+')[0]
(Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash -eq $expected
```

显示 `True` 表示安装包与发布页的校验值一致。显示 `False` 时请重新下载同一版本的两个文件，再次校验。

</details>

## 打开面板与退出

- **展开与收起**　将鼠标移到屏幕顶部中央，稍作停留。移开鼠标自动收起。点图钉可保持展开，再点一次取消固定。
- **翻页**　点顶部圆点切换页面，或在面板上滚动鼠标滚轮。内容较长时，滚轮用于上下查看，按住 **Shift** 再滚动即可翻页。
- **常驻灵动岛**　在「设置 → 面板与交互」打开「常驻灵动岛」，收起后可以看到 CPU 和内存用量。计时期间会显示当前阶段和剩余时间，点一下就能跳到计时器所在页。这里还可以选择显示器、调整悬停和收起时间。
- **找到托盘图标**　看任务栏右侧时钟附近，或点向上的小箭头展开隐藏图标。左键点 NotchBase 图标可展开或收起面板，右键打开快捷操作菜单。
- **退出应用**　关闭设置窗口后仍可从屏幕顶部打开面板。要完全退出，在托盘菜单选择退出，或在设置窗口按 **Ctrl+Q**。

<p align="center">
  <img src="windows-compact.png" width="150" alt="常驻灵动岛显示 CPU 与内存占用">
  &nbsp;&nbsp;&nbsp;
  <img src="windows-compact-timer.png" width="150" alt="计时开始后显示剩余时长">
</p>

## 两页五个模块

| 页面 | 模块 | 试试看 |
| --- | --- | --- |
| 第 1 页 | CPU 与内存 | 查看处理器负载和内存用量，按需要调整刷新间隔和各核心显示。 |
| 第 1 页 | 文件中转 | 拖入本机文件或文件夹，再从卡片拖出。列表只记录路径，清空列表会保留原件。 |
| 第 1 页 | 文字暂存 | 拖入文字或手动输入并保存。点一段复制完整原文，保留换行和缩进。 |
| 第 2 页 | 专注计时 | 选择专注或休息，直接调时、分、秒。暂停或结束后点重置，回到本轮的类型和完整时长。 |
| 第 2 页 | 常用入口 | 添加应用、文件或项目目录。可在模块设置里选择每页显示 1 至 10 项。 |

要在项目目录打开终端，请在文件夹入口旁点「…」，选择用终端打开。「常用入口设置 → 首选终端」默认优先使用 Windows Terminal，找不到时使用 PowerShell。也可手动选用 Windows Terminal、PowerShell 或命令提示符。

## 整理页面与添加卡片

点齿轮打开「模块与页面」。在设置窗口按 **Ctrl+K**，选择「常用入口」可直接打开前 6 项。想精简菜单，可在「常用入口设置」关闭「将前 6 个入口加入快捷操作」。

- **调整页面**　点右上角的页数选择 1 至 6 页。点模块旁的页码换页，点「…」调整顺序。点页标题或「预览」，再点一次或按 **Esc** 结束预览。
- **管理模块**　点模块旁的齿轮打开独立设置。关闭开关可暂停使用。点「… → 移除模块」后，随附模块可从「已移除」重新添加。
- **试用世界时钟**　把 `%LOCALAPPDATA%\Programs\NotchBase\SharedCards` 粘贴到资源管理器地址栏，找到 `WorldClock.notchmodule`。把它拖到「模块与页面」预览，核对内容后确认安装。拖到屏幕顶部则会进入文件中转。
- **分享卡片**　macOS 和 Windows 都能打开同一份 [`.notchmodule` 文件](INSTALL-MODULES.md)。在共享卡片旁点「… → 查看与导出」即可导出副本。需要自定义交互时，可[开发 Windows 模块](WINDOWS-MODULES.md)。

<p align="center"><img src="windows-settings.png" width="750" alt="窗口中按页管理五个随附模块"></p>

## 退出后保留什么

配置和已安装的共享卡片保存在 `%LOCALAPPDATA%\NotchBase`。文件中转和文字暂存默认开启退出恢复，文件路径和保存过的文字以明文留在本机。两份列表可在各自的模块设置里单独关闭恢复，关闭时清理对应的本机副本。计时器保留两种默认时长，当前计时随退出结束。

**卸载**时在 Windows「设置 → 应用 → 已安装的应用」找到 NotchBase。卸载程序询问是否清理个人数据时，选择「否」可在重装后继续使用。

## 常见问题

- **文件拖入时提示读取失败**　文件来源有时只能提供部分路径。这批文件会留在原处，已有列表保持原样。请在「文件中转」点「选择文件」或「＋」重新选择文件或文件夹。
- **看到设置损坏的提示**　原设置保留在 `settings.recovered.json`，两份列表的退出恢复会暂停。可以在对应的模块设置中分别重新开启，原列表会与当前暂存的内容合并。
- **暂存列表只可查看**　先打开提示中的文件夹，取回需要的文字或路径。可以修复记录后重启应用。想重新开始暂存，请先备份原列表，再在对应的模块设置里关闭并重新开启「退出后恢复」。
- **提示其他会话已更新记录**　请保留当前草稿，关闭其他会话中的 NotchBase，再重新打开应用读取最新内容。

- **移到顶部没有展开**　从开始菜单再次打开 NotchBase，在「面板与交互」检查「悬停展开」和所选显示器。使用全屏应用时可先退出全屏再试。
- **中转文件找不到了**　文件移动或改名后，请从新位置重新拖入。外接磁盘上的文件需要接回磁盘后使用。
- **双击卡片后出现应用选择**　选择 NotchBase 作为打开方式，也可以在「模块与页面」点「导入…」选择文件。
