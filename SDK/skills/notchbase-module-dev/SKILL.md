---
name: notchbase-module-dev
description: 在 NotchBase 中探索现有用法，设计、创建、改进或评审 macOS 和 Windows 模块。适用于用户想少做一步、排查卡片行为、比较新版 SDK、复用官方交互，或处理 NotchBase 的 .notchmodule、.notchplugin 和模块工程。
---

# NotchBase 模块助手

从用户想完成的一次操作出发。先确定平台、已有工具、希望看到的结果，以及要保留的内容。沿用用户已做的决定，只在答案会改变方案时提问。

## 选择这次要做的事

- **问用法或哪里不方便**　查[按需求找能力](references/capabilities.md#先试现有用法)，给出最短的操作路径和预期结果。区分随附模块、另装示例与用户自己的版本。现有设置足够时到此结束。
- **想做一个工具**　固定文字、时钟、网页可直接交付[共享卡片](references/capabilities.md#只需要复制看时间或打开网页)。需要动态数据、输入或持久状态，再从[示例和官方模块](references/patterns.md)选起点。用户已经指定原生模块时直接沿用。
- **继续改已有模块**　先读当前项目、清单和已有决定。根据这次的新痛点重新查[能力索引](references/capabilities.md)，核实源码、设置和目标平台是否已经支持。保留身份、署名、数据、已有选项与兼容目标。只改本次需要的行为。
- **只想听建议、评审或比较新版**　只读对照现有实现和目标版本公开接口。优先看数据丢失、重复提醒、闲置开销、重复实现和多余步骤。用具体操作说明发现、收益和取舍，通常只列最值得改的一到三项。注明哪些能直接设置、哪些需要改代码，采用新接口是否提高最低版本。缺少原版本依据时只说明当前可用的做法。

## 随着需求变化重新选择

每次新增或修改行为，重新看这一步涉及的输入、常看状态、触发事件、窄屏优先级和离开后的数据。把用户选择保留在当前项目已有的说明或对话里。已放弃的方案只在相关条件变化时重提。建议与本次交付分开，尤其是联网、后台任务、提醒和新增数据保存。

例如用户说“清单太挤”，先分清是面板卡片太多、每页待办太多，还是窄屏按钮被挤掉。分别检查页码、模块设置或[实际分配宽度](references/layout.md)。用户接着说“只关心全部完成”，再看[结果提醒](references/notices.md)，保留此前的布局选择。

## 开发原生模块

从实际开发包读取 `VERSION` 和 `README.md`。单独安装的 Skill 也以目标包公开声明为准。只有仓库时，包内 `macOS/` 对应 `SDK/`，`Windows/` 对应 `windows/`。读[接口、清单与版本](references/authoring.md)，按实际引用的最高要求填写最低版本。已有工程直接修改。新项目用独立目录和自己的标识，双端分别构建和打包。

### 创建与迭代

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
- 常看状态用[紧凑指示](references/layout.md#长期显示一个状态)，关键事件用[紧凑通知](references/notices.md)。先更新卡片，进度复用句柄，完成或失败另发结果。底座负责未读、返回摘要和跳转。
- [卡片设置、编辑、投放](references/authoring.md#操作输入与数据)从用户操作进入。[持续任务](references/authoring.md#让计时跨重启并只提醒一次)按需约定离线时间与提醒次数。按[尺寸协商](references/layout.md)得到的实际空间重排。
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
- 分页和列表按本次改动选择空白、单页、比一页多一项、跨页勾选、键盘与深色悬停、草稿取消、末项提醒与清空。保存失败时保留原值并允许重试。用标准版退出重开验证已保存的内容。
- Windows 用同一个 PowerShell 进程执行环境准备和命令。通过 `-InvokeAction` 传多个动作时，在 PowerShell 窗口内直接调用脚本并传数组。跨进程的 `-File` 只传单个动作。检查失败时记录首个有效错误、退出码与执行阶段，分享前去掉个人路径和输入数据。
- 分开报告编译、自动检查、预览互动、标准版安装的证据。交叉编译后列出目标桌面的待验步骤。安装、更新日常模块和公开分享按用户授权执行。
- 原生模块交付源码目录、平台、最低版本、`.notchplugin`、对应 `.sha256`、安装步骤与数据说明。更新用更高的三段版本号，检查原来的开关、分页和数据。

交付时给一个能马上试的操作和可见结果。例如“拖入两行文字，在快捷操作里点完成下一项，剩余数量应从 2 变为 1”。用户再次提出需求时，从这次操作和现有版本继续。
