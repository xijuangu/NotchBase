# NotchBase Module Kit

用这个开发包做出一张能直接安装的卡片。[从自己的卡片开始](#从自己的卡片开始)，或跟着喝水计数示例完成首次安装和升级。作者只需解压开发包和准备对应平台的工具链。使用者安装 NotchBase 2.10.1 后，双击收到的 `.notchplugin` 即可预览。

**想从现成的卡片开始？** Mac 的 7 个随附模块与 Windows 的 4 个随附模块都能用公开 SDK 独立构建。打开[对应版本的源码清单](https://github.com/xijuangu/NotchBase/blob/v2.10.1/docs/SDK-PARITY.md#随附模块源码)，选一个带 `module.json` 的项目，例如「专注计时」。复制整个目录，在源码和清单里使用自己的标识、名称、署名与存储键，再用 `pack` 打包。

「AI 额度」另有[独立构建步骤](https://github.com/xijuangu/NotchBase/blob/v2.10.1/docs/RELEASING.md#ai-额度)和[连接说明](https://github.com/xijuangu/NotchBase/blob/v2.10.1/docs/AI-QUOTA.md)。下载对应版本的仓库源码，把解压后的开发包路径传给 Mac 或 Windows 的构建脚本。开发包的「额度示例」使用合成数据，适合离线试排版。

## 从这里找答案

| 需求 | 解压后直接阅读 |
| --- | --- |
| 让 AI 帮忙，或把现有模块改好 | [通用提示词与练习](#让编程助手帮忙) · [模块开发 Skill](skills/notchbase-module-dev/SKILL.md) |
| 选接口、填清单、做独立设置、拖放和快捷操作 | [接口、版本与数据](skills/notchbase-module-dev/references/authoring.md) |
| 分文件开发、保护临时工作、跟踪任务 | [多文件工程与任务](skills/notchbase-module-dev/references/authoring.md#按功能拆分源码) · [双端分组清单](#试用分组清单) · Mac `Examples/Draft` · Windows `Examples/Session` |
| 提醒一次，更新下载进度，完成或失败再通知 | [紧凑通知与命令行练习](skills/notchbase-module-dev/references/notices.md) |
| 调整卡片宽高、让内容随空间变化、在顶部长期显示状态 | [尺寸协商与紧凑指示](skills/notchbase-module-dev/references/layout.md) |

以上指南与示例都在包内。首次安装编译工具或补齐依赖时可能需要联网。想先看看两种能力怎样配合，可以直接[试用传输助手](#试用传输助手)。

## 做第一个模块

在解压后的开发包根目录打开终端，按所用平台运行下列命令。先阅读生成的源码。确认可以运行后，再执行带信任参数的步骤。

### Apple 芯片 Mac

需要 macOS 14 或更新版本、带 Swift 6 的 Xcode 或命令行工具、Python 3。

```sh
cd macOS
python3 module.py doctor
python3 module.py init ../Water
python3 module.py check ../Water
python3 module.py dev ../Water --trust
python3 module.py test ../Water --trust
python3 module.py pack ../Water
```

### Windows 11 x64

需要 .NET 10 SDK 和 PowerShell。将开发包解压到本地普通文件夹，在 PowerShell 中运行。

```powershell
Set-Location Windows
.\Module.ps1 doctor
.\Module.ps1 init ..\Water
.\Module.ps1 check ..\Water
.\Module.ps1 dev ..\Water -Trust
.\Module.ps1 test ..\Water -Trust
.\Module.ps1 pack ..\Water
```

在 Mac 上为 Windows 打包时，准备 PowerShell 7（`pwsh`）、.NET 10 SDK 和匹配的 WPF 引用包。在开发包根目录用 `pwsh -NoProfile -File Windows/Module.ps1 doctor` 检查环境，核对列出的 WPF 引用包版本，再[创建一个空项目并运行 `check`](skills/notchbase-module-dev/references/authoring.md#在-mac-上构建-windows-模块) 验证实际编译。卡片预览和桌面验收回到 Windows 运行。

| 命令 | 检查点 |
| --- | --- |
| `doctor` | 在创建项目前检查工具链，按提示补齐缺少的工具 |
| `init` | 在新目录或空目录创建 `module.json` 和 `Module.swift` 或 `Module.cs` |
| `check` | 编译并检查打包信息，模块代码保持未运行状态 |
| `dev` | 试用卡片、紧凑提示、快捷操作和设置。可以停用再启用模块，关闭预览后继续 |
| `test` | 在独立进程里创建视图，切换可见性，停用并重新启用。指定的操作只在首次启用时执行，业务结果可在预览中核对 |
| `pack` | 在项目目录生成 `.notchplugin` 和 `.notchplugin.sha256`。同版本再次打包会替换这两份文件 |

Windows 的 `check` 还会读取程序集元数据，将标识、标题、简介和完整类型名与清单核对。Mac 在 `dev` 和 `test` 启动模块后核对实际标识和标题。

预览和测试使用临时配置。原生代码以你当前账户的权限运行，可以访问文件和网络。请先审阅代码和来源，再传入 `--trust` 或 `-Trust`。

## 试一次投放

在上面所选的平台目录里，先读 `Examples/DropCount`。下列命令会送入两份本地临时文件，再调用「清除结果」。把 `files` 换成 `text` 可以试两行中文。

- Mac　`python3 module.py test Examples/DropCount --trust --drop files --action clear`
- Windows　`.\Module.ps1 test .\Examples\DropCount -Trust -Drop files -InvokeAction clear`

看到 `PASS drop files` 表示模块已接收样例。再用 `dev` 打开展开预览，在 Mac 拖入预览窗口，在 Windows 拖到卡片上，核对显示的数量和清除结果。换成自己的模块时，把 `clear` 改为已注册的操作标识，或省略操作参数。只收特定文件的模块，可以在预览中拖入符合条件的样例。

## 试用分组清单

在 `macOS` 或 `Windows` 目录打开 `Examples/Pages`，阅读 `module.json` 和两个源码文件。下面的命令依次送入两行文字、逐项完成、清理已完成项，预期收到一次结果提醒。预览用临时数据。

- Mac　`python3 module.py test Examples/Pages --trust --drop text --action complete --action complete --action clear`
- Windows　`.\Module.ps1 test .\Examples\Pages -Trust -Drop text -InvokeAction complete,complete,clear`

Windows 的多动作命令请直接粘贴到 PowerShell 窗口运行。用 `pwsh -File` 从另一个进程启动时，`complete,complete,clear` 会作为一个动作名传入。[查看数组写法](skills/notchbase-module-dev/references/authoring.md#查错与交付)。

想看键盘焦点和勾选效果，可以运行 `python3 module.py dev Examples/Pages --trust` 或 `.\Module.ps1 dev .\Examples\Pages -Trust`。在预览里添加三项，按 Tab 移动焦点，再按空格勾选。Mac 的键盘导航范围由系统设置决定。

用 `python3 module.py pack Examples/Pages` 或 `.\Module.ps1 pack .\Examples\Pages` 打包，双击生成的 `.notchplugin`，核对来源后在标准版安装。

1. 点「新增」或拖入六行文字。默认每页两项，试着在第一和第三页各勾选一项。
2. 将每页项数改为四项，先取消，检查仍有三页。再保存，确认列表变为两页。
3. 从应用菜单完全退出并重开。确认顺序和两处勾选都保留，剩下四项。
4. 完成最后一项，打开铃铛核对只有一条结果。再取消勾选并重新完成同一项，确认提醒仍只有一条。清理已完成项后重开，检查空列表。

标准版面板把键盘焦点留给正在使用的应用。想顺序完成任务，可以在「快捷操作」里选「分组清单 → 完成下一项」。

想改成自己的清单，可以在副本中更换标识、标题和署名，再给每页项数增加一个选项。Mac 改 `Module.swift` 的 `Options.sizes`，Windows 改 `Checklist.cs` 的 `PageSizes`。两端都可以把 `[2, 4, 6]` 改成 `[2, 3, 4, 6]`。第一项是默认值。保存「3 项」后重开，六条待办应分成两页。参阅[存储边界与失败处理](skills/notchbase-module-dev/references/authoring.md#保存和验证分页清单)。

## 从自己的卡片开始

在平台目录运行一条命令，用自己的标识、标题和署名创建项目。把示例里的标识和作者换成自己的。命令会检查这三项并生成最小卡片，保留已有目录里的内容。

- Mac　`python3 module.py init ../Note --id dev.example.note --title 速记 --author Example`
- Windows　`.\Module.ps1 init ..\Note -Id dev.example.note -Title 速记 -Author Example`

修改 `Module.swift` 或 `Module.cs`，执行上面的 `check`、`dev`、`test` 和 `pack`，把路径换成新目录。编译失败时，从第一条报错中的文件和行号开始。入口类型名与清单的 `type` 保持一致，Mac 入口类需要能用 `()` 创建。

### 告诉用户模块能做什么

自建项目会在 `module.json` 中写入 `"minimumHostVersion": "2.5.0"` 和 `"capabilities": []`。根据模块实现的接口填写数组，示例见两端的 `Examples/DropCount`。安装前会显示最低版本和模块功能。原生代码还可以使用当前账户的文件和网络，请在分享时说明数据用途。

| 写入数组的名称 | Mac 接口 | Windows 接口 |
| --- | --- | --- |
| `actions` | `ModuleActionProviding` | `IModuleActionProvider` |
| `fileDrop` | `FileDropReceiving` | `IFileDropReceiver` |
| `textDrop` | `TextDropReceiving` | `ITextDropReceiver` |
| `compactNotices` | `CompactNoticeProviding` | `ICompactNoticeProvider` |
| `moduleLayout` | `ModuleLayoutProviding` | `IModuleLayoutProvider` |

最后两项需要把 `minimumHostVersion` 设为 `2.6.0` 或更高。快捷操作和拖放可以从 `2.5.0` 开始。Windows 引用结构化指示或 `NaturalSize` 时最低为 `2.7.0`。显式指定通知类型或请求从卡片打开设置需要 2.9.0。原来的六字段项目（如喝水计数）继续使用格式 1。Windows 的快捷操作和拖放从 2.5.0 起提供，使用时需在格式 2 清单中列出相应功能。可对照[完整项目清单](skills/notchbase-module-dev/references/authoring.md#项目与版本)。

从 2.10.1 开发包起，`check` 和 `pack` 会核对入口类型与 `capabilities`，指出可以静态确认的缺项和多写项。若 `DropCount` 漏了 `textDrop`，按提示补成 `["actions", "fileDrop", "textDrop"]`，再跑 `check`。Windows 的外部基类可能提供额外能力，可信预览与安装还会核对实际实现。

### 试用传输助手

在解压后的平台目录中打开独立预览。传输助手 1.1.0 用合成数据模拟传输，最低宿主为 2.9.0。点「传输设置」可以选择是否在完成提醒中显示文件大小。

| 平台 | 预览命令 |
| --- | --- |
| Mac | `python3 module.py dev Examples/Transfer --trust` |
| Windows | `.\Module.ps1 dev .\Examples\Transfer -Trust` |

1. 点「模拟下载」，再点「推进至 90%」。已经出现的通知会原位更新。点「完成下载」，完成结果会排在进度之后。试着在预览里改成标题显示，或者打开减弱动态效果。
2. 在「宽度上限」依次选择「标准」「适中」「宽敞」。观察进度条位置、下载速度和剩余时间。将示例申请的宽度从 560 改到 480，重开预览核对。
3. 用 `test` 替换 `dev` 检查尺寸和启停。改用 `pack` 并去掉 `--trust` 或 `-Trust`，双击输出的 `.notchplugin` 安装。导入窗口会列出「紧凑通知」与「自适应布局」。

**先看状态，再看事件。** 卡片和紧凑指示始终反映任务的最新状态。紧凑通知临时借用顶部，进度更新复用同一个句柄，完成或失败再单独发一条。面板已展开时，进度临时显示在标题处，结果在标题下方显示约 6 秒。铃铛保留本次运行最近 50 条结果。用户静音后，卡片仍然可用。通过 `CompactNoticeDelivery` / `ICompactNoticeDelivery` 明确指定类型。用 `ModuleSettingsHost` / `IModuleSettingsHost` 请求打开自己的设置。

原版按钮要在 `dev` 中点。想让 `test` 也能触发下载，给示例副本[加上演练操作](skills/notchbase-module-dev/references/notices.md#给示例加可测试的操作)。分别验证进度占一条、加上完成共两条，以及[三档宽度与 420 窄屏的分配结果](skills/notchbase-module-dev/references/layout.md#卡片怎样变宽或变高)。

### 在 Mac 的卡片上输入文字

展开的面板把键盘留给当前应用。需要输入时，让按钮触发一个已注册的操作，在操作回调内同步调用 `presentEditor`。卡片与快捷操作菜单就能打开同一个编辑窗口。先在清单里写 `"capabilities": ["actions"]`。

在入口类实现 `HostedModule` 和 `ModuleActionProviding`，保留原来的标识、标题和图标。以下片段假设已有一个名为 `NoteEditor` 的 SwiftUI 输入视图。

```swift
private weak var host: (any ModuleHost)?
func connect(to host: any ModuleHost) { self.host = host }
func makeExpandedView() -> AnyView { AnyView(EditButtonView()) }
var moduleActions: [ModuleAction] {
    [ModuleAction(id: "edit", title: "写一条", icon: "pencil") { [weak self] in
        self?.host?.presentEditor(title: "速记", content: AnyView(NoteEditor()))
    }]
}
```

把按钮视图放在入口类外面。需要编辑某一行时，先记录选中的行，再调用 `perform("edit")`。编辑器返回 `false` 时保留用户的草稿，保存或取消时调用 `host?.dismissEditor()`。

```swift
private struct EditButtonView: View {
    @Environment(ModuleAction.perform) private var perform
    var body: some View {
        Button("写一条") { _ = perform("edit") }
    }
}
```

用 `dev` 分别点击卡片按钮和「快捷操作」检查编辑、保存、取消。用 `python3 module.py test ../Note --trust --action edit` 调用注册的操作。`test` 依次执行指定的操作，界面点击、输入结果和重启恢复需要另外试用。Windows 对应的命令为 `.\Module.ps1 test .\Examples\DropCount -Trust -InvokeAction clear,clear`。请使用操作标识，同一标识可以多次传入。

## 安装、重启、升级

1. 双击 `Water/org.example.hydration-1.0.0.notchplugin`，选好页码，核对作者、版本与来源。勾选「我信任此模块的来源」并安装。也可以在「设置 → 模块与页面」导入。
2. 在面板点三次「+1 杯」。退出 NotchBase 再打开，应仍为 3 杯。停用再启用一次，计数应保持不变。在模块设置把目标改成 12 杯，核对卡片显示 3 / 12 杯。固定后，Mac 紧凑提示左侧显示杯数 3，Windows 常驻灵动岛显示 3/12。
3. 在 `Module.swift` 中将 `supportsUndo = false` 改为 `supportsUndo = true`，Windows 对应 `Module.cs` 中的 `SupportsUndo`。把 `module.json` 的 `version` 改成 `1.1.0`，保留标识和署名。
4. 重跑 `check`、`test`、`pack`，导入新生成的 1.1.0 文件并确认更新。打开原页，加一杯到 4 杯，点「撤销上一杯」回到 3 杯。此示例只撤销最近一次添加，退出或停用后保留计数。

## 在 Windows 试用常驻指示

在 `Windows` 目录运行 `.\Module.ps1 dev .\Examples\Quota -Trust`。选「单个」「并排左侧」和「并排右侧」，点「切换示例」轮播百分比与金额。点「切换宽度」可以固定为 127 DIP。用 `test` 替换 `dev` 查看各位置的实际分配。

简单状态用 `SetCompactText`。Windows 版从 2.7.0 起会自动测量并整体居中。要分别提供名称、数值和进度，在 `module.json` 中写入 `"minimumHostVersion": "2.7.0"`，在 `Activate` 中使用以下代码。

```csharp
if (context is ICompactIndicatorHost host)
    host.SetCompactIndicator(new CompactIndicator(
        Text: "账户", Value: "68%", Progress: .68, Width: CompactWidth.Flexible(96, 144)));
```

`Automatic` 沿用尺寸回调或自然宽度。`ContentFit` 贴合当前内容，`Fixed(127)` 固定宽度，`Flexible(96, 144)` 在范围内调整。宽度均指内容区，受屏幕空间约束。对齐可选 `CompactAlignment.Center`、`Leading`、`Trailing`。内容变化后直接提交新的状态。仅调整尺寸偏好时用 `InvalidateCompactLayout()`。实现 `IModuleLayoutProvider` 时在清单声明 `moduleLayout`，可通过 `space.NaturalSize` 读取测量结果。

## 试用其他示例

两端都带有 `Examples/DropCount`、`Examples/FocusLab` 和 `Examples/LocalStatus`。从上面的平台目录继续执行，把命令中的 `../Water` 或 `..\Water` 换成对应示例目录，直接从 `check` 开始。

- **投放计数**　把 `Examples/DropCount` 打包安装。在 Windows 上将两个本地文件拖到展开的「投放计数」卡片。Mac 先把它排在本页其他接收模块之前，拖到顶部，看到目标名称「投放计数」时松手。核对「2 个文件或文件夹」。再拖入一段选中的文字，核对字符数。从「快捷操作」点「清除结果」。示例只在内存中保留数量。
- **便笺草稿（Mac）**　给 `Examples/Draft` 拖入一个临时附件，停用再启用，附件仍在。更新和重新安装前，`replacementWarning` 会提示先移除附件。[试用步骤](skills/notchbase-module-dev/references/authoring.md#在-mac-上保护草稿和拖出文件)也覆盖编辑器保存和移除后的清理。
- **轻计时**　选择 15 秒并开始，收起面板。到点后重新展开查看完成状态。暂停、继续、重置后核对所选时长。退出应用或停用后保留时长，下一次手动开始。面板由宿主控制，固定、全屏或编辑时可稍后查看。
- **本地状态**　将开发包中的 `Data/Quota.json` 复制到本机普通文件夹，在卡片中选中这份副本。把副本里的 `percent` 从 36 改为 0，保存后点「刷新」，剩余额度应变为 0%。还可以试用 `Data/Build.json` 和 `Data/Services.json`。卡片或紧凑指示可见时约每 30 秒复查。选取的路径保存在本机，上次有效数据留在本次内存中。换文件或清除选择时重新开始。
- **随手计数**　旧版作者入口继续可用。在 `macOS` 下运行 `bash build_plugin.sh --example`，或在 `Windows` 下运行 `.\Build-Plugin.ps1 -Source .\Examples\Counter\Counter.cs -Author NotchBase -Version 1.0.0 -Output .\Counter.notchplugin`。此示例展示最初的平台接口，喝水计数提供统一的升级练习。

本地状态接受最大 64 KiB 的本地普通 JSON 文件。文件夹和文件都应使用真实路径。根对象提供标题、更新时间和 1 至 3 行数据，可加到期时间。时间使用 UTC，例如 `2026-12-20T12:00:00Z`。每行包含 `label`，并选用整数 `percent`（0 到 100）或文字 `value`。可选的 `status` 支持 `ok`、`warning`、`error`。同一个文件暂时不可读时，卡片标明上次有效结果。示例只展示数据，文件由你自己的工具更新。

## 做成自己的模块

在首次分享前，把 `org.example.hydration` 换成独有标识，同时更新源码和 `module.json` 的标题、简介及类型名，填写自己的署名。模块版本使用三段数字。模块身份由标识和署名共同确定，同一模块应沿用这两项，并按版本递增。

Mac 可查阅 `macOS/Sources/NotchBaseSDK/` 的 Swift 接口和视图组件，Windows 对应 `Windows/SDK/Module.cs` 和 `ModuleUI.cs`。两端共用信息与行为约定，分别编译。分享时附带适用平台、所需 NotchBase 版本、数据与权限说明、安装文件和校验文件。使用 2.3 的新界面组件或展示接口时，请提示接收者先升级到 2.3.0。

### 让编程助手帮忙

用能读写文件的编程助手打开解压目录。复制下面这段，替换平台、用途和希望验证的动作。安装过技能的助手也可以直接调用 `$notchbase-module-dev`。把提示词交给普通编程助手时，保留文件路径即可。

```text
请读当前 NotchBase 开发包的 VERSION、README.md 和 skills/notchbase-module-dev/SKILL.md，在独立目录为【Apple 芯片 Mac / Windows 11 x64，选一个】制作【我的模块】。用户可以【进行什么操作】，卡片显示【结果】，重启后保留【哪些数据】。先查 references/authoring.md、对应平台的公开接口和最接近的示例。按需声明能力和最低版本。先做 doctor 和 check，说明数据用途和权限。我确认运行后再做 test 和 dev。交付源码、.notchplugin、SHA-256 和安装步骤，分别列出自动检查、实际试用与待验项。
```

**需要提醒或自适应时，追加这一段。** 例子用模拟数据，换成实际项目时保留想要的规则。

```text
请同时读技能目录的 references/notices.md、references/layout.md 和平台目录的 Examples/Transfer。只用公开 SDK 和平台接口，这组接口至少需要 2.9.0。按项目全部接口中要求最高的版本填写 minimumHostVersion，例如分组清单仍用 2.10.0。用按钮模拟导出从 68% 到 90% 再到成功或失败。给卡片加一个打开自身设置的按钮。卡片与紧凑指示显示最新进度，开始发送进度，更新原句柄，结束另发结果。显式区分两种类型，由宿主提供摘要和未读管理。静音、过期或停用后妥善收尾。理想卡片 560 × 128，依实际宽度排版，小于 440 时进度换行，达到 530 再显示剩余时间。检查三档和 420 窄屏、单侧文字、标题和通知结束后的恢复。给出能实际触发通知的操作或预览步骤。
```

**练习升级后保留数据**

> 请阅读这个 NotchBase Module Kit 的 VERSION、README.md 和 skills/notchbase-module-dev/SKILL.md。仅用开发包，在独立目录为当前平台制作喝水计数模块。点三次后重启仍显示 3 杯，停用再启用保持计数。再升级到支持撤销的版本，保留页码和计数，加一杯再撤销应回到 3 杯。先展示源码与数据用途，运行前核对信任范围。交付源码、两个版本的安装文件与 SHA-256，分别列出已验证结果和需要我试用的步骤。

[离线开发指南](skills/notchbase-module-dev/references/authoring.md) · [安装与移除](https://github.com/xijuangu/NotchBase/blob/main/docs/INSTALL-MODULES.md) · [MIT 许可](https://github.com/xijuangu/NotchBase/blob/main/LICENSE)
