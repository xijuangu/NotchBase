# NotchBase Module Kit

用这个开发包做出一张能直接安装的卡片。[从自己的卡片开始](#从自己的卡片开始)，或跟着喝水计数示例完成首次安装和升级。作者只需解压开发包和准备对应平台的工具链。使用者安装 NotchBase 2.8.0 后，双击收到的 `.notchplugin` 即可预览。

标准版随附的「AI 额度」也可以从同一份源码独立打包。参考 [Mac 版](https://github.com/xijuangu/NotchBase/tree/main/Sources/NotchBase/AIQuota)、[Windows 版](https://github.com/xijuangu/NotchBase/tree/main/windows/NotchBase/AIQuota)与[连接说明](https://github.com/xijuangu/NotchBase/blob/main/docs/AI-QUOTA.md)。开发包的「额度示例」使用合成数据，适合离线试排版。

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

最后两项需要把 `minimumHostVersion` 设为 `2.6.0` 或更高。快捷操作和拖放可以从 `2.5.0` 开始。原来的六字段项目继续使用格式 1。

### 试用传输助手

在解压后的平台目录中打开独立预览。示例只模拟传输，数据来自模块本身。

| 平台 | 预览命令 |
| --- | --- |
| Mac | `python3 module.py dev Examples/Transfer --trust` |
| Windows | `.\Module.ps1 dev .\Examples\Transfer -Trust` |

1. 点「模拟下载」，再点「推进至 90%」。已经出现的通知会原位更新。点「完成下载」，完成结果会排在进度之后。试着在预览里改成标题显示，或者打开减弱动态效果。
2. 在「宽度上限」依次选择「标准」「适中」「宽敞」。观察进度条位置、下载速度和剩余时间。将示例申请的宽度从 560 改到 480，重开预览核对。
3. 用 `test` 替换 `dev` 检查尺寸和启停。改用 `pack` 并去掉 `--trust` 或 `-Trust`，双击输出的 `.notchplugin` 安装。导入窗口会列出「紧凑通知」与「自适应布局」。

在 UI 线程从 Mac 的 `connect(to:)` 或 Windows 的 `Activate` 获取发送入口。更新进度时复用句柄，结束或失败另发一条。用户静音或提醒已经播完时，继续更新模块自己的卡片。[查看两端代码与字段说明](https://github.com/xijuangu/NotchBase/blob/main/docs/NATIVE-MODULES.md#紧凑通知)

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
- **轻计时**　选择 15 秒并开始，收起面板。到点后重新展开查看完成状态。暂停、继续、重置后核对所选时长。退出应用或停用后保留时长，下一次手动开始。面板由宿主控制，固定、全屏或编辑时可稍后查看。
- **本地状态**　将开发包中的 `Data/Quota.json` 复制到本机普通文件夹，在卡片中选中这份副本。把副本里的 `percent` 从 36 改为 0，保存后点「刷新」，剩余额度应变为 0%。还可以试用 `Data/Build.json` 和 `Data/Services.json`。卡片或紧凑指示可见时约每 30 秒复查。选取的路径保存在本机，上次有效数据留在本次内存中。换文件或清除选择时重新开始。
- **随手计数**　旧版作者入口继续可用。在 `macOS` 下运行 `bash build_plugin.sh --example`，或在 `Windows` 下运行 `.\Build-Plugin.ps1 -Source .\Examples\Counter\Counter.cs -Author NotchBase -Version 1.0.0 -Output .\Counter.notchplugin`。此示例展示最初的平台接口，喝水计数提供统一的升级练习。

本地状态接受最大 64 KiB 的本地普通 JSON 文件。文件夹和文件都应使用真实路径。根对象提供标题、更新时间和 1 至 3 行数据，可加到期时间。时间使用 UTC，例如 `2026-12-20T12:00:00Z`。每行包含 `label`，并选用整数 `percent`（0 到 100）或文字 `value`。可选的 `status` 支持 `ok`、`warning`、`error`。同一个文件暂时不可读时，卡片标明上次有效结果。示例只展示数据，文件由你自己的工具更新。

## 做成自己的模块

在首次分享前，把 `org.example.hydration` 换成独有标识，同时更新源码和 `module.json` 的标题、简介及类型名，填写自己的署名。模块版本使用三段数字。模块身份由标识和署名共同确定，同一模块应沿用这两项，并按版本递增。

Mac 可查阅 `macOS/Sources/NotchBaseSDK/` 的 Swift 接口和视图组件，Windows 对应 `Windows/SDK/Module.cs` 和 `ModuleUI.cs`。两端共用信息与行为约定，分别编译。分享时附带适用平台、所需 NotchBase 版本、数据与权限说明、安装文件和校验文件。使用 2.3 的新界面组件或展示接口时，请提示接收者先升级到 2.3.0。

### 让编程助手帮忙

把解压目录交给助手，指定平台，再复制这段提示词。

> 请阅读这个 NotchBase Module Kit 的 VERSION、README.md 和 skills/notchbase-module-dev/SKILL.md。仅用开发包，在独立目录为当前平台制作喝水计数模块。点三次后重启仍显示 3 杯，停用再启用保持计数。再升级到支持撤销的版本，保留页码和计数，加一杯再撤销应回到 3 杯。先展示源码与数据用途，运行前核对信任范围。交付源码、两个版本的安装文件与 SHA-256，分别列出已验证结果和需要我试用的步骤。

[开发指南](https://github.com/xijuangu/NotchBase/blob/main/docs/NATIVE-MODULES.md) · [安装与移除](https://github.com/xijuangu/NotchBase/blob/main/docs/INSTALL-MODULES.md) · [MIT 许可](https://github.com/xijuangu/NotchBase/blob/main/LICENSE)
