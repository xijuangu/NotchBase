# 在 Windows 上开发模块

[首页](../README.md) · [安装别人分享的模块](INSTALL-MODULES.md) · [Swift 模块开发](MODULES.md)

想分享时钟、文字模板和网页入口时，优先制作 [`.notchmodule` 卡片](INSTALL-MODULES.md#自己写一张卡片)。同一个文件可以在 macOS 和 Windows 标准版中预览、安装、升级和导出。

需要自定义交互、局部状态或独立设置时，可以用 C# 和 WPF 编写 Windows 模块。下面的示例会把「随手计数」放在面板里。目标次数和进度在重启后保留。

从空目录开始可用[独立开发包](NATIVE-MODULES.md#从独立开发包开始)的 `Module.ps1` 生成喝水计数项目。用 `dev` 预览卡片和设置，用「显示卡片」切换可见性，用「模拟唤醒」验证到期提醒。取消勾选「启用模块」后，旧菜单和投放入口随即失效。重新勾选会创建新实例，沿用本次预览中写入的设置。关闭窗口后清除这些临时设置。下文保留直接打包已有 C# 文件的方式。

## 先试一张卡片

在 Windows 11 x64 上准备 [.NET 10 SDK](https://dotnet.microsoft.com/download/dotnet/10.0) 和 PowerShell。下载[独立模块开发包](NATIVE-MODULES.md)，在解压后的 `Windows` 目录打开 PowerShell。

```powershell
.\Build-Plugin.ps1 -Source .\Examples\Counter\Counter.cs -Author NotchBase -Version 1.0.0 -Output .\Counter.notchplugin
```

双击 `Counter.notchplugin`，核对内容，勾选信任来源并确认安装。

1. 在「模块与页面」找到「随手计数」，确认开关已启用。把它移到常用页面。
2. 在卡片上点两次加号，数字变成「2 / 8 次」。打开模块设置，选择目标 12 次，再次展开面板检查「2 / 12 次」。
3. 翻页、停用再启用，或退出应用后重新打开。结果仍为「2 / 12 次」。点「清零」即可重新开始。

[完整示例源码](../windows/Examples/Counter/Counter.cs)包含按钮、进度条、设置和本地保存。原生模块与宿主在同一进程运行，拥有相同的文件和系统访问权限，加入模块前请先检查源码。

## 编写自己的模块

在开发包的 `Windows` 目录创建 `Greeting.cs`，保存以下代码。

```csharp
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using NotchBase.SDK;

[NotchModule("org.example.greeting", "问候", Summary = "一句简短的提示")]
public sealed class Greeting : INotchModule
{
    public FrameworkElement CreateView(IModuleContext context) =>
        new TextBlock
        {
            Text = "今天先做最重要的一件事。",
            Foreground = Brushes.White,
            TextWrapping = TextWrapping.Wrap
        };
}
```

将下面的作者名换成你的署名，执行命令后双击生成的 `Greeting.notchplugin`。

```powershell
.\Build-Plugin.ps1 -Source .\Greeting.cs -Author 'Example' -Version 1.0.0
```

更新时改用更高版本，预览中确认新旧版本。单个模块有多份源码时，可在自己的工程里引用 `SDK/NotchBase.SDK.csproj`，编译后将 `-Source` 指向模块的 DLL。

### 随个人版编译的可选流程

需要将多张卡片随应用一起维护时，把示例放入仓库的 `LocalModules\Windows\Greeting\Greeting.cs`。从托盘退出正在运行的应用，在仓库根目录打开 PowerShell。

```powershell
.\windows\Build-Personal.ps1
if ($?) { .\build\windows\personal\NotchBase.exe }
```

修改源码或移除部分模块后，重复这一步。构建失败时请先查看错误，上次生成的程序可能仍包含旧模块。**移除最后一个模块后**，从托盘退出个人版，再从开始菜单打开已安装的 [NotchBase 标准版](WINDOWS.md#安装与升级)。构建脚本发现源码目录为空时会保留原来的输出。

- 每个模块使用一个子目录，例如 `LocalModules\Windows\Greeting\`。构建脚本收集这一层的 `.cs` 源文件。采用原始文件和目录，显式写出所需的 `using`。
- 用 `public` 具体类实现 `INotchModule`，提供公开无参构造函数，添加 `[NotchModule]`。
- 标识符遵循[共享卡片的标识规则](INSTALL-MODULES.md#自己写一张卡片)。总长最多 80 字节，每段最多 63 字节，均以小写字母开头。例如将 `org.example.2card` 写成 `org.example.card2`。首段 `shared` 保留给共享卡片。同一标识出现多次时，宿主按类型全名排序，保留第一项并提示。
- 标题、说明和图标由宿主绘制。图标可以使用 Segoe Fluent Icons 的字符，例如 `Icon = "\uE8EF"`。标准卡片主体约 356 DIP 宽，背景为深色。可用 `IModuleLayoutProvider` [申报理想尺寸](NATIVE-MODULES.md#自适应布局)。为纯图标按钮设置可访问名称，内容随可用宽度排列。
- `LocalModules` 已列入仓库忽略规则。个人版将源码编译成 `NotchBase.Personal.dll` 并随宿主输出。标准版和个人版均可导入共享卡片与原生模块。

## 生命周期与设置

用户可以把已启用的原生模块放在[常驻灵动岛](WINDOWS.md#自定义常驻灵动岛)。收起时，宿主优先展示模块提交的紧凑状态。旧模块保留标题入口。用户关闭鼠标穿透后可点击入口展开对应页面，宿主在显示卡片时调用 `CreateView`。

[SDK 接口](../windows/SDK/Module.cs)由宿主在 UI 线程调用。构造函数仅初始化状态，后台任务从激活时开始。需要持续刷新的内容，在激活时订阅可见性，在停用时解除订阅。

| 时机 | 模块入口 | 建议做法 |
| --- | --- | --- |
| 启用或从移除列表恢复 | `Activate(context)` | 恢复状态，按需订阅事件。 |
| 显示卡片、切页或更新布局 | `CreateView(context)` | 每次返回一个新的 WPF 元素。跨页状态保存在模块对象中。 |
| 打开独立设置 | `IConfigurableModule.CreateSettingsView(context)` | 返回浅色设置内容，修改时即时保存。文件导入的模块启用后可打开设置。 |
| 停用、移除或退出 | `Deactivate()` | 取消后台任务、停止计时器、解除事件绑定。 |

使用 `context.Read("goal")` 读取当前模块的值。键缺失时返回 `null`。`context.Write("goal", "12")` 成功时返回 `true`，传入 `null` 可删除该键。若写入失败，请把下拉框恢复到上次保存的值，方便直接重试。可用 `context.Notify("目标达成")` 提供简短反馈，计数器在向上达到目标时提醒一次。

设置按模块标识隔离，每个模块最多 32 项。键长上限为 64，值长上限为 4096，按 UTF-16 代码单元计。设置以明文保存在当前账户的 NotchBase 数据目录，请将凭据交给系统凭据管理器。设置、顺序和页码跟随标识保留，切回标准版后可继续使用其他卡片。

在 UI 线程调用上下文。异步工作完成后，通过视图的 `Dispatcher` 回到 UI 线程并核对任务仍然有效。模块停用或设置窗口关闭后，对应的上下文失效。为自己的事件处理器和异步任务处理错误，避免影响其他卡片。

### 保存字符串列表

从 2.10.0 起，可在 `Activate` 收到的上下文上使用 [`IModuleListStorage`](../windows/SDK/ModuleActivity.cs)。`ReadList(key)` 返回快照，键不存在时得到空列表。`WriteList(key, values)` 整表替换，传入 `[]` 删除。以下三个上限常量会编译进模块，使用它们仍可将最低宿主设为 2.10.0。

| 上限 | 范围 |
| --- | --- |
| `MaxLists` | 每个模块最多 32 个非空列表，与短设置分开计数。单个列表没有单独的条数上限。 |
| `MaxKeyLength` | 键最多 64 个 UTF-16 代码单元，不能为空或全是空白。 |
| `MaxItemLength` | 每项最多 32,767 个 UTF-16 代码单元，不能为 `null`。 |

键和内容均需有效的 UTF-16，用 C# 的 `string.Length` 计长。投放入口按 UTF-8 接收最多 64 KiB 的文字，可能超过一项的长度。例如保存最近一次文字投放时，先检查整段文字，避免从表情符号中间截断。

```csharp
static bool SaveText(IModuleContext context, string text)
{
    if (text.Length > IModuleListStorage.MaxItemLength)
    {
        context.Notify("文字过长，请缩短后重试。");
        return false;
    }
    if (context is IModuleListStorage lists && lists.WriteList("latest", [text])) return true;
    context.Notify("未能保存，请保留原文并重试。");
    return false;
}
```

所有模块共用的设置文件序列化后最多 8 MiB，包含 JSON 转义、其他设置和布局。返回 `false` 时原列表保持不变。请检查输入和上下文是否有效，再尝试减少内容或排查保存问题。写入成功后再更新卡片和发送提醒。

返回 `true` 表示当前上下文已接受，也包括内容未改变。预览只存在内存中，安装或更新时的写入随本次操作一起提交。验证持久化时，在标准版安装后写入，完全退出并重开，再检查 `ReadList`。

### 任务、设置草稿和临时工作

开发包的 [Session](../windows/Examples/Session) 演示如何将持续任务放在卡片里。最低宿主为 2.10.0。阅读示例后，在开发包的 `Windows` 目录运行 `.\Module.ps1 test Examples/Session -Trust -InvokeAction task-6,start,stop`，再用 `dev` 打开可交互预览。

- 用 [`IModuleActivity`](../windows/SDK/ModuleActivity.cs) 的单调时间计算本轮任务。隐藏后保留截止任务，停止纯显示刷新。返回事件与唤醒回调可能相继到达，完成的任务只提交一次结果。
- `ICompactViewProvider` 提供新的只读 WPF 视图。按 `paired` 调整单项和并排布局，使用 `SetCompactPriority` 提议自动模式的优先级。用户的手动选择优先。
- 实现 `IDraftSettingsModule` 时，通过传入设置视图的草稿上下文写入，取消会放弃修改。保存后用 `SettingsChanged` 更新卡片。共享控件见 [ModuleSettingsUI](../windows/SDK/ModuleSettingsUI.cs) 和 [ModuleCardUI](../windows/SDK/ModuleCardUI.cs)。例如，说明文字可用 `ModuleSettingsUI.Label("每秒刷新", color: ModuleSettingsUI.Tone.Muted)`，主按钮可用 `ModuleSettingsUI.ButtonFor("应用", apply, style: ModuleSettingsUI.ButtonStyle.Primary)`。
- 活动中退出会打断工作时，返回 `IModuleWithPendingWork.PendingWorkWarning`。如需系统通知，使用 `SystemNotificationAttribute` 公开单独开关，再从当前上下文取得 `ISystemNotificationHost`。详细约定见[任务接入指南](../SDK/skills/notchbase-module-dev/references/authoring.md#在-windows-上处理持续任务)。

### 紧凑状态、可见性和唤醒

从 `Activate` 接收的上下文用 `context is IModulePresentation presentation` 判断可用能力。需要在设置修改后更新紧凑状态时，请使用这份 `presentation`。例如[喝水计数](../windows/Examples/Hydration/Hydration.cs)在设置窗口用临时上下文保存杯数目标，随即用启用时保留的接口更新灵动岛。

初次读取 `IsVisible`，后续监听 `VisibilityChanged`。展开卡片或紧凑指示可见时刷新，收起、切页或完全滚出视区时暂停界面任务。停用时解除事件并放开上下文。

- `SetCompactText` 传入最多 24 个 UTF-16 代码单元的单行文本。传入 `null` 回到标题。内容改变时才提交。
- `Resumed` 用于从系统睡眠返回后校准截止时刻。到点时更新卡片，用紧凑通知提醒。需要展示整张卡片时，可以像轻计时示例一样通过 `RequestReveal()` 请求短暂展开。开启常驻灵动岛的鼠标穿透、用户正在拖动或使用菜单、前台应用处于全屏等情况下，宿主会返回 `false`。请保留完成状态，用户可在紧凑区或下次手动打开时查看。
- [ModuleUI](../windows/SDK/ModuleUI.cs) 提供数值、进度、状态和操作按钮。可参考[轻计时](../windows/Examples/FocusLab/Module.cs)与[本地状态](../windows/Examples/LocalStatus/Module.cs)。使用这些接口时请注明需要 NotchBase 2.3.0。
- `ModuleUI.ActionButton` 默认居中。2.8 起可以设置 `HorizontalContentAlignment = HorizontalAlignment.Stretch`，在按钮里放整行状态，让各行数值靠右对齐。可参考 [AI 额度](../windows/NotchBase/AIQuota/AccountCard.cs)。

### 发送提醒和调整卡片尺寸

紧凑通知和自适应布局都从 2.6.0 开始，可分别启用。[传输助手](../windows/Examples/Transfer/Module.cs)使用这两项，并通过 `ICompactIndicatorHost` 分开提交 `Value` 和 `Progress`，窄屏优先保留完整百分比。示例 1.1.0 使用 2.9.0 的显式通知类型和卡片设置入口。面板展开时，进度使用标题，结果显示在标题下方。

- **任务进度**　声明 `compactNotices`，实现 `ICompactNoticeProvider`，在 `Activate` 中取得 `context as ICompactNoticeDelivery`。通过 [Post](../windows/SDK/CompactNotice.cs) 发送 `Post(notice, NoticeKind.Progress)`，用 `ticket?.Update(NoticeSide.Right, value: "90%", progress: .9)` 更新已有右段。完成或失败另发 `Post(result, NoticeKind.Result)`。结果保留在最近通知，底座处理提示音、未读和解锁后的摘要。若要支持 2.6.0 至 2.8.1，沿用 `ICompactNoticeHost.Post(notice)`。新底座把带进度条的旧消息识别为进度。`Deactivate` 释放引用。`IModuleContext.Notify` 用于普通反馈。
- **卡片设置**　实现 `IConfigurableModule`，使用自己的启用上下文，在用户点击可见卡片中的按钮时调用 `(context as IModuleSettingsHost)?.RequestSettings()`。独立窗口支持任务栏和 Alt+Tab。在主设置里打开时仍为子窗口。返回 `true` 表示已显示，包含用户取消的情况。此接口和显式通知类型要求最低宿主 2.9.0。
- **卡片宽高**　声明 `moduleLayout`，实现 [IModuleLayoutProvider](../windows/SDK/ModuleLayout.cs)。`IdealSize` 按 `ModuleSurface` 返回理想尺寸，`LayoutDidChange` 按 `allocation.Size` 重排。`ModuleSide` 表示布局侧别，`NoticeSide` 用于更新通知。
- **验收**　试试[按操作 ID 触发通知](../SDK/skills/notchbase-module-dev/references/notices.md#给示例加可测试的操作)和[四种宽度的预期结果](../SDK/skills/notchbase-module-dev/references/layout.md#卡片怎样变宽或变高)。开启鼠标穿透后，普通点击仍交给下方窗口，用户通过已配置的唤醒方式查看来源。

### 让常驻指示随内容变化

只有一行状态时，继续用 `presentation.SetCompactText("Kimi 68%")`。使用 Windows 版 2.7.0 或更高版本时，原有模块就能按实际字体和图标排版。宿主会保留 `IdealSize` 给出的宽度，省略宽度时按内容收缩。单个入口默认整体居中，两个入口各自在自己的区域内居中。

想单独显示数值、图标或进度时，在 [module.json](../windows/Examples/Quota/module.json) 中设置 `"minimumHostVersion": "2.7.0"`，从 `Activate` 得到的上下文提交完整状态。以下示例把图标、名称、数值和进度排成一组。

```csharp
if (context is ICompactIndicatorHost host)
{
    host.SetCompactIndicator(new CompactIndicator(
        Text: "Kimi", Value: "68%", Progress: 0.68, Icon: "\uE9D9",
        Alignment: CompactAlignment.Center, Width: CompactWidth.Flexible(96, 144)));
}
```

| 希望的效果 | `Width` |
| --- | --- |
| 沿用尺寸回调，未指定宽度时贴合内容 | `CompactWidth.Automatic`（默认） |
| 始终按当前内容测量 | `CompactWidth.ContentFit` |
| 轮播多个账户时保持相同宽度 | `CompactWidth.Fixed(127)` |
| 为频繁变动的数字留出空间，限制最长内容 | `CompactWidth.Flexible(96, 144)` |

尺寸用 DIP 表示，指内容区，点击边距由宿主另加。宽度策略优先于 `IdealSize` 的宽度，实际分配受屏幕和另一侧内容约束。整体对齐可以选 `Center`、`Leading` 或 `Trailing`。宿主在窄空间先收起进度条，再缩短或隐藏名称，尽量保留图标和数值。空间只够图标时显示图标。

- `Text` 和 `Value` 分别接受最多 24 个 UTF-16 代码单元的单行文字。把关键数字和单位一起放进 `Value`。省略 `Icon` 沿用模块图标，指定时使用一个符号，例如 `"\uE9D9"`。进度范围是 0 到 1。
- 每次提交都会替换上一次完整状态。传入 `null` 或无效内容时恢复图标和标题。更新数字后由宿主合并同一帧内的变化。紧凑通知结束后，恢复最新状态。
- 需要尺寸回调时，实现 `IModuleLayoutProvider` 并声明 `moduleLayout`。对 `ModuleSurface.Indicator`，可在 `IdealSize` 读取 `space.NaturalSize`（整组内容的自然尺寸）和 `space.Available`（可用空间），在 `LayoutDidChange` 读取 `allocation.Size`（分配结果）。只修改尺寸偏好时调用一次 `host.InvalidateCompactLayout()`。在测量回调中仅读取状态。
- 仅通过上下文提供紧凑指示时，`capabilities` 可以是空数组。引用新接口或 `NaturalSize` 的代码都需要 2.7.0，包括仅探测该接口的代码。若要支持更早的宿主，请使用 `SetCompactText`。

在开发包的 `Windows` 目录试用[额度示例](../windows/Examples/Quota/Module.cs)。选择「单个」「并排左侧」或「并排右侧」，点「切换示例」浏览百分比和金额，点「切换宽度」比较自动与固定宽度。示例数据随代码提供。连接真实账户时，使用标准版随附的[AI 额度](AI-QUOTA.md)。[完整模块源码](../windows/NotchBase/AIQuota)和[独立构建脚本](../windows/Modules/AIQuota/Build.ps1)可供参考。

```powershell
.\Module.ps1 dev .\Examples\Quota -Trust
.\Module.ps1 test .\Examples\Quota -Trust
.\Module.ps1 pack .\Examples\Quota
```

## 快捷操作和拖放

先打开 [投放计数示例](../windows/Examples/DropCount/Module.cs)和配套[清单](../windows/Examples/DropCount/module.json)。它能接收文件与文字，并提供「清除结果」。在 `Windows` 目录执行以下命令可验证操作标识，再把两个本地文件拖到预览卡片上。

```powershell
.\Module.ps1 test .\Examples\DropCount -Trust -InvokeAction clear,clear
.\Module.ps1 dev .\Examples\DropCount -Trust
```

在 `module.json` 中填写 `"minimumHostVersion": "2.5.0"` 和相应的 `capabilities`。每个接口对应一项声明。

- **`actions`**　实现 `IModuleActionProvider`，返回当前可用的 `ModuleAction`。使用稳定标识和简短、可辨认的标题。宿主在打开菜单和点击操作时都会读取列表，请把实际工作放在回调里。前 64 个候选中默认最多显示 6 项。2.10.0 起实现 `IExtendedModuleActions` 可提供 8 项，也可指定仅有一项时直接显示操作。同一模块的标识和标题分别去重，保留首个有效项。长度上限分别为 80 和 40 个 UTF-16 代码单元。
- **`fileDrop`**　实现 `IFileDropReceiver.ReceiveFiles`。展开的卡片一次可以接收最多 128 个本地文件或文件夹。上限按去重前的数量计算，交付时保留先后顺序。网络位置、目录链接和失效路径会让整次投放取消。
- **`textDrop`**　实现 `ITextDropReceiver.ReceiveText`。支持 UTF-8 最多 64 KiB 的非空白文字，保留换行和制表符。含其他控制字符的文字会被拒绝。

同时提供文件与文字时优先按文件处理。宿主只向指针下的那张卡片交付一次。先检查业务条件，接受后返回 `true`。返回 `false` 时请保持卡片原有内容。用户可以从提示确认是否接收。耗时工作移到后台，在 `Deactivate` 时取消。可用两个接收模块测试拖到不同目标、拖出取消和停用后的行为。

## 验证和分享

用[独立开发包](NATIVE-MODULES.md#从独立开发包开始)创建项目后，在开发包的 `Windows` 目录运行以下命令。将 `..\Water` 换成项目路径。先审阅源码，确认可以用当前账户运行后再加 `-Trust`。

```powershell
.\Module.ps1 check ..\Water
.\Module.ps1 test ..\Water -Trust
.\Module.ps1 pack ..\Water
```

用标准版安装项目目录中生成的 `.notchplugin`，试一次翻页、开合、停用和重启。分享时附上安装文件、SHA-256、适用的 NotchBase 版本、权限与数据保存说明，以及一步可验证的试用操作。macOS 原生模块使用 [Swift SDK](MODULES.md)，两端通用的时钟、文字和链接可另附一份共享卡片。

维护 NotchBase 源码时，在仓库根目录运行 `dotnet run --project windows/SdkChecks -c Release`。[SDK 检查](../windows/SdkChecks/Program.cs)在独立程序集里编译示例，用临时设置验证开关、重启恢复、设置窗口和异常处理。
