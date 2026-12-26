---
name: notchbase-module-dev
description: 用 NotchBase Module Kit 为 macOS 或 Windows 创建、修改、调试、打包可导入的 .notchplugin。用户提到开发 NotchBase 模块、module.json、卡片尺寸、常驻指示、紧凑通知、快捷操作、拖放、独立设置或升级兼容时使用。
---

# NotchBase 原生模块

先用用户的话说清楚要完成的一次操作、预期结果和需要保留的数据。用户已给出平台和取舍时直接沿用。只有文字模板、时钟或链接时，可建议两端通用的 `.notchmodule`。用户指定原生模块时按下面的流程做。

## 定位项目与接口

1. 找到用户提供的开发包根目录，先读 `VERSION`、`README.md`，按该版本的公开 API 编写。技能单独安装时也要找到实际开发包。只有主仓库时，Mac 的 `macOS/` 对应 `SDK/`，Windows 的 `Windows/` 对应 `windows/`。
2. 已有项目先读 `module.json` 和源码，保留标识、署名与用户数据。新建项目放独立目录，使用自己独有的标识。只需编译模块。双端各生成一套工程和安装文件。
3. 读[接口与清单](references/authoring.md)，匹配最接近的示例与公开声明。按需求再读下表。只声明实现的能力，最低宿主版本取所用接口的最高要求。

| 用户想要 | 先看 |
| --- | --- |
| 顶部一直显示状态、跟随卡片宽度重排、控制进度条长度 | [布局与紧凑指示](references/layout.md)，双端 `Examples/Transfer`，Windows `Examples/Quota` |
| 完成时提示、更新同一任务进度、取消提醒、静音仍可用 | [紧凑通知与自动演练](references/notices.md)，双端 `Examples/Transfer` |
| 列表分页、未保存提示、计时与恢复、配置草稿 | [模块生命周期和多文件工程](references/authoring.md#按功能拆分源码)，双端 [Examples/Pages](references/authoring.md#保存和验证分页清单)，Mac `Examples/Draft`，Windows `Examples/Session`，相关新接口要求 2.10.0 |
| 操作按钮、收文件或文字、保存设置、编辑输入 | [操作和数据](references/authoring.md#操作输入与数据)，`Examples/DropCount` 和根目录 README 的 Mac 编辑器示例 |
| 定时、休眠恢复、可见时刷新、读取本地状态 | `Examples/FocusLab`、`Examples/LocalStatus` 和根目录 `Data/` |

## 创建与迭代

在对应的平台目录运行。把示例身份和路径换成用户项目的值。已有项目跳过 `init`，省略全部身份参数会生成喝水计数练习。

**Apple 芯片 Mac**　macOS 14 及以上、Swift 6、Python 3。在 `macOS` 目录运行。

```sh
python3 module.py doctor
python3 module.py init ../MyModule --id dev.example.note --title 速记 --author Example
python3 module.py check ../MyModule
```

**Windows 11 x64**　.NET 10 SDK、PowerShell，预览需要 x64 .NET 10 桌面运行时。在 `Windows` 目录运行。

```powershell
.\Module.ps1 doctor
.\Module.ps1 init ..\MyModule -Id dev.example.note -Title 速记 -Author Example
.\Module.ps1 check ..\MyModule
```

跨平台时先确认执行环境。Mac 上有 `pwsh`、.NET 10 SDK 和匹配的 WPF 引用包即可[交叉编译 Windows 项目](references/authoring.md#在-mac-上构建-windows-模块)。把需要 Windows 的试用步骤随包交付，分别列出编译和桌面验收结果。

修改 `Module.swift` 或 `Module.cs` 和清单后再 `check`。拆分源码时按[文件命名规则](references/authoring.md#按功能拆分源码)填写 `sources`，Windows 辅助文件可用 `TaskList.cs`。先处理第一条编译错误，核对入口类型、标题、最低版本和协议。Mac 用稳定的 `let id`，SwiftUI 的 `Binding` 可用 `set: { model.update($0) }` 转发更新。公开接口位于 `macOS/Sources/NotchBaseSDK/` 或 `Windows/SDK/`。使用可选宿主能力时保留后备行为。

- 2.10.1 开发包会在 `check`、`pack` 核对入口实现与清单。先处理指出的缺项、多写项和最低版本，再用可信预览核对运行时行为。保留并核对产物版本与摘要，命令失败时勿交付上次留下的同名文件。
- 从公开 SDK 与平台接口实现完整交互。遇到缺口先用独立项目说明缺少哪个接口，提出兼容旧包的 SDK 变更和验收方法。官方随附模块同样遵循这一步骤。
- 常驻指示显示当前状态，由用户选择展示位置。事件提醒用 `compactNotices`，先更新卡片，再发通知。进度复用句柄，完成或失败独立发送。把系统通知和展开整个面板留给明确的需求。
- 2.9.0 起从 `CompactNoticeDelivery` / `ICompactNoticeDelivery` 显式指定结果与进度。结果会进入本次运行的最近 50 条记录，锁屏和息屏时由底座汇总。模块只提交适合回看的文案。需要旧版时用原单参数接口，发送时包含进度条的消息按进度处理。
- 需要从卡片进入模块设置时，用 `ModuleSettingsHost.requestSettings()` 或 `IModuleSettingsHost.RequestSettings()`。用当前可见卡片的按钮触发，核对关闭与取消。此接口和显式通知类型都需要 `minimumHostVersion` 至少为 `2.9.0`。
- 尺寸用 `moduleLayout`。区分卡片、指示、通知和标题。测量时只读状态，按实际分配重排。`compactNotices` 和 `moduleLayout` 从 2.6.0 起可用。Windows 引用结构化指示或 `NaturalSize` 时最低为 2.7.0。
- 计时与进度恢复先约定离线时间是否计入。分别试暂停重开、运行中重开、跨过目标后再次唤醒和静音，按任务保存已提醒状态。参考[持续任务](references/authoring.md#在-windows-上处理持续任务)。
- 在 UI 线程用本次启用的上下文。隐藏时暂停界面刷新，停用时取消任务、移除订阅、释放句柄。只读写需求涉及的数据。用模拟数据测试，真实密钥留在用户的凭据存储中。

## 验收与交付

先审阅模块代码、说明数据用途与权限。`dev` 和 `test` 会以当前用户权限执行代码，只在来源可信且获得运行授权后加信任参数。`check` 和 `pack` 可独立执行。

| 操作 | Mac | Windows |
| --- | --- | --- |
| 启停与视图 | `python3 module.py test ../MyModule --trust` | `.\Module.ps1 test ..\MyModule -Trust` |
| 交互预览 | `python3 module.py dev ../MyModule --trust` | `.\Module.ps1 dev ..\MyModule -Trust` |
| 生成安装文件 | `python3 module.py pack ../MyModule` | `.\Module.ps1 pack ..\MyModule` |

- 拖放模块先用 `test` 送入样例，再用 `dev` 实际拖入。Mac 加 `--drop files` 或 `--drop text`，Windows 加 `-Drop files` 或 `-Drop text`。一次送入两份临时文本文件或两行文字，在快捷操作前执行。旧包请先看 `module.py --help` 或 `Get-Command .\Module.ps1 -Syntax` 是否列出该选项。
- 对已注册的快捷操作，在 `test` 末尾加 `--action 操作标识` 或 `-InvokeAction 操作标识`。普通按钮在 `dev` 中点击。涉及通知时核对实际消息条数、静音和失效后的业务状态。在标准版里检查点提醒回源、未读、返回摘要、模块设置和停用撤回。涉及尺寸时验证三档、420 窄屏、指示和标题，Mac 加测刘海分侧。
- 分页和列表至少试空白、单页、比一页多一项、跨页勾选、键盘与深色悬停、草稿取消、末项提醒与清空。保存失败时保留原值并允许重试。用标准版退出重开验证已保存的内容。
- Windows 用同一个 PowerShell 进程执行环境准备和命令。通过 `-InvokeAction` 传多个动作时，在 PowerShell 窗口内直接调用脚本并传数组。跨进程的 `-File` 只传单个动作。检查失败时记录首个有效错误、退出码与执行阶段，分享前去掉个人路径和输入数据。
- 分开报告编译、自动检查、预览互动、标准版安装的证据。交叉编译后列出目标桌面的待验步骤。安装、更新日常模块和公开分享按用户授权执行。
- 交付源码目录、平台、最低版本、`.notchplugin`、对应 `.sha256`、安装步骤与数据说明。更新用更高的三段版本号，检查原来的开关、分页和数据。
