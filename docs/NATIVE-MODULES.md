# 给 NotchBase 做一个可安装的模块

[首页](../README.md) · [只想安装别人发来的文件](INSTALL-MODULES.md) · [Swift SDK](MODULES.md) · [Windows SDK](WINDOWS-MODULES.md)

**编译一次自己的模块，双击就能在标准版里试用。** 下载 [NotchBase 2.10.1 模块开发包修订版](https://github.com/xijuangu/NotchBase/releases/download/v2.10.1/NotchBase-v2.10.1-ModuleKit-r2.zip)（[SHA-256](https://github.com/xijuangu/NotchBase/releases/download/v2.10.1/NotchBase-v2.10.1-ModuleKit-r2.zip.sha256)），解压后选择 `macOS` 或 `Windows` 目录。内含项目模板、独立预览、SDK 源码和示例。使用者收到单个 `.notchplugin` 文件，就能直接导入已安装的 NotchBase。

**跟着开发包做**　[按需求找能力](../SDK/skills/notchbase-module-dev/references/capabilities.md) · [官方模块与示例](../SDK/skills/notchbase-module-dev/references/patterns.md) · [通用提示词](../SDK/README.md#让编程助手帮忙) · [接口与清单](../SDK/skills/notchbase-module-dev/references/authoring.md) · [通知练习](../SDK/skills/notchbase-module-dev/references/notices.md) · [尺寸与指示](../SDK/skills/notchbase-module-dev/references/layout.md)。解压后在 `skills/notchbase-module-dev/references/` 就能离线阅读这些指南。

要试用源码中的新接口，可在仓库根目录运行 `python3 scripts/package_module_kit.py`，再从 `build/release` 解压与源码同版本的开发包。安装新模块时请核对它要求的最低应用版本。

如果想让两端直接打开同一份时钟、文字模板或网页列表，可以[用纯文本写一张共享卡片](INSTALL-MODULES.md#自己写一张卡片)。下面的示例适合需要交互、状态或独立设置的工具。

## 从独立开发包开始

开发新模块时，可以直接从**喝水计数**这个可持久化的项目开始。现有应用继续使用标准版。先按平台准备下文所列的工具，再在解压目录中选择一组命令。每次运行 `dev` 和 `test` 前先核对源码。它们会用当前系统账户的权限启动独立进程，预览期间使用临时配置。

| 目标 | Mac，在 `macOS` 目录 | Windows，在 `Windows` 目录 |
| --- | --- | --- |
| 检查工具链 | `python3 module.py doctor` | `.\Module.ps1 doctor` |
| 创建自己的卡片 | `python3 module.py init ../Note --id dev.example.note --title 速记 --author Example` | `.\Module.ps1 init ..\Note -Id dev.example.note -Title 速记 -Author Example` |
| 创建喝水计数示例 | `python3 module.py init ../Water` | `.\Module.ps1 init ..\Water` |
| 编译并检查清单 | `python3 module.py check ../Water` | `.\Module.ps1 check ..\Water` |
| 试用界面，关窗后继续 | `python3 module.py dev ../Water --trust` | `.\Module.ps1 dev ..\Water -Trust` |
| 验证视图和生命周期 | `python3 module.py test ../Water --trust` | `.\Module.ps1 test ..\Water -Trust` |
| 生成安装文件和校验值 | `python3 module.py pack ../Water` | `.\Module.ps1 pack ..\Water` |

创建自己的卡片时，将后续命令中的 `Water` 换成 `Note`。在 [开发包说明](../SDK/README.md#从自己的卡片开始) 查看功能声明、Mac 的编辑窗口和快捷操作测试。

`Water` 中有一份 `module.json` 与 `Module.swift` 或 `Module.cs`。清单填写 `id`、`title`、`summary`、`author`、`version` 和 `type`，最后一项是入口类型名。第一次分享前使用自己的标识与署名，之后沿用。安装包名称由标识与版本组成，例如 `org.example.hydration-1.0.0.notchplugin`。

两端的 `check` 都会编译并校验清单。Windows 通过程序集元数据同时核对标识、标题、简介和完整类型名。Swift 模块可以在运行时决定标识和标题，Mac 会在你信任代码并运行 `dev` 或 `test` 时将两项与清单核对。

用标准版安装，点击三次，退出再打开。接下来按[升级练习](../SDK/README.md#安装重启升级)开启撤销、增加版本号并重新打包。更新后进度与所在页应保留。也可以把[随包助手指引](../SDK/skills/notchbase-module-dev/SKILL.md)交给开发工具，用同样的操作验收它的结果。

从 2.10.0 开发包起，多个源文件可以在 `module.json` 的 `sources` 里逐一列出。把入口和辅助文件放在清单旁边，Mac 可写 `["Module.swift", "ListCard.swift"]`，Windows 可写 `["Module.cs", "Duration.cs"]`。已有单文件工程可沿用默认入口。使用新增的任务、草稿、拖出和卡片控件时，将 `minimumHostVersion` 设为 `2.10.0`。

### 按需求选示例

- **列表、翻页和工作保护**　用双端的 [Examples/Pages](../SDK/README.md#试用分组清单) 检查翻页、深色勾选、保存和重开。在 Mac 的 `Examples/Draft` 试一次保存、取消和重新打开。
- **持续任务与紧凑指示**　在 Windows 的 `Examples/Session` 体验倒计时、成对读数、菜单操作和设置草稿。
- **改造一张现成的卡片**　[随附模块源码与验证方式](SDK-PARITY.md#随附模块源码)列出了所有项目。给自己的版本取独立的反向域名标识，同时换掉源码和清单中的身份，以及本机存储使用的键和文件名。

| 想做的功能 | Swift | C# |
| --- | --- | --- |
| 处理文件或文字、提供快捷操作 | [投放计数](../SDK/Examples/DropCount/Module.swift) | [投放计数](../windows/Examples/DropCount/Module.cs) |
| 保存杯数、设定目标和撤销 | [喝水计数](../SDK/Examples/Hydration.swift) | [喝水计数](../windows/Examples/Hydration/Hydration.cs) |
| 暂停、继续、更新紧凑状态与到点提示 | [轻计时](../SDK/Examples/FocusLab/Module.swift) | [轻计时](../windows/Examples/FocusLab/Module.cs) |
| 选择本地文件、显示进度与部分故障 | [本地状态](../SDK/Examples/LocalStatus/Module.swift) | [本地状态](../windows/Examples/LocalStatus/Module.cs) |
| 发送进度与结果提醒、调整卡片和指示宽度 | [传输助手](../SDK/Examples/Transfer/Module.swift) | [传输助手](../windows/Examples/Transfer/Module.cs) |
| 轮播名称、百分比、进度和金额 | — | [额度示例](../windows/Examples/Quota/Module.cs) |
| 接入实际服务、按可见性刷新及发送提醒 | [AI 额度 · Swift](../Sources/NotchBase/AIQuota) | [AI 额度 · C#](../windows/NotchBase/AIQuota) |

在平台目录运行上表的 `check`、`dev`、`test` 和 `pack`，把项目目录换成 `Examples/Transfer`、`Examples/DropCount`、`Examples/FocusLab` 或 `Examples/LocalStatus`。用户选择平时常驻的模块。传输助手通过紧凑通知报告进度，轻计时演示请求短暂展开面板。两种场景都要在卡片上保留结果。

### 本地状态的数据约定

开发包的 `Data/` 目录有三份[可编辑的样本](../Examples/LocalStatus)。将生成结果的工具与显示结果的卡片分开。模块读取用户选择的本机普通 `.json` 文件，最大 64 KiB。请选择本地真实路径。读取时会检查文件、上级目录和所在卷，遇到重定向或网络位置时提示重新选择。

```json
{
  "title": "今日额度",
  "updatedAt": "2026-12-20T11:45:00Z",
  "items": [
    { "label": "剩余", "percent": 0, "status": "warning" },
    { "label": "重置", "value": "18:00" }
  ]
}
```

- 根对象包含 `title`（1 至 40 个 Unicode 标量）、`updatedAt` 与 `items`。可以添加晚于更新时间的 `expiresAt`。均使用示例中的 UTC 整秒格式。达到截止时刻即标为过期。
- `items` 包含 1 至 3 行。每行填写 `label`（1 至 24），选择整数 `percent`（0 至 100）或文字 `value`（1 至 64）之一。可选 `status` 为 `ok`、`warning` 或 `error`，默认 `ok`。采用可见单行文字，去掉首尾空白，字段名唯一且仅使用上述字段。
- 用户选取文件后立即检查。卡片或紧凑提示可见时约每 30 秒复查，也可手动刷新。读同一文件失败时标出最近有效结果，换源或清除选择后丢弃旧值。路径保存在模块设置中，报告只保存在内存里。示例只读本地数据，生成和认证工作由外部工具负责。

以下两节保留单独打包源文件或 DLL 的用法，适用于已有项目。

## 在 Mac 上做一个计数器

准备 Apple 芯片 Mac、macOS 14 或以上、带 Swift 6 的 Xcode 或命令行工具和 Python 3。在开发包的 `macOS` 目录运行以下命令。

```sh
bash build_plugin.sh --example
shasum -a 256 Counter.notchplugin
```

双击 `Counter.notchplugin`，在预览中选择放置页面，核对来源并安装。点一次「+1」，然后在模块设置把步长改为 5。下次点按时数字会加 5。示例会保存步长，计数留在当前实例里。

### 改成自己的工具

复制 [Counter.swift](../SDK/Examples/Counter.swift) 成 `Habit.swift`。把类中的 `id` 改为 `org.example.habit`，`title` 改为「习惯打卡」，同时更新 `summary`。保留原有的 `CounterModule` 类型名即可。正式发布前请换成自己独有的标识和署名。

```sh
bash build_plugin.sh --type CounterModule --id org.example.habit \
  --title 习惯打卡 --author Example --version 1.0.0 --summary 记录今天完成的次数 \
  --output Habit.notchplugin Habit.swift
```

打包工具会生成入口、编译模块、检查动态库并进行本机临时签名。类型需能通过 `()` 创建，遵循 [NotchModule](../SDK/Sources/NotchBaseSDK/ModuleAPI.swift)。多个 Swift 文件可直接按顺序列在命令末尾。需要文件拖放、文字、快捷操作或独立编辑器时，查看 [Swift 可选接口](MODULES.md#接口和生命周期)。

## 在 Windows 上做一个计数器

准备 Windows 11 x64、[.NET 10 SDK](https://dotnet.microsoft.com/download/dotnet/10.0) 和 PowerShell。在开发包的 `Windows` 目录运行以下命令。

```powershell
.\Build-Plugin.ps1 -Source .\Examples\Counter\Counter.cs -Author NotchBase -Version 1.0.0 -Output .\Counter.notchplugin
Get-FileHash .\Counter.notchplugin -Algorithm SHA256
```

双击生成的文件，核对来源并安装。在面板上点两次加号，打开设置，将目标改为 12 次。退出重开后还能看到「2 / 12 次」。

### 从已有工程打包

编辑 [Counter.cs](../windows/Examples/Counter/Counter.cs) 中的 `[NotchModule]` 标识、名称和说明，修改界面后再次打包。使用自己的 WPF 工程时，目标框架用 `net10.0-windows`，引用开发包里的 `SDK/NotchBase.SDK.csproj`。向工具传入已经编好的模块 DLL 即可。

```powershell
.\Build-Plugin.ps1 -Source .\Habit.dll -Author Example -Version 1.0.0 -Output .\Habit.notchplugin
```

程序集使用 Any CPU 或 x64，包含一个带 `[NotchModule]` 的公开具体类，提供公开无参构造函数，实现 [INotchModule](../windows/SDK/Module.cs)。`CreateView` 每次返回一个新 WPF 元素，`IConfigurableModule` 可以提供独立设置。更多例子见 [Windows 开发指南](WINDOWS-MODULES.md)。

## 紧凑通知

进度只临时展示，短进度约 3 秒。结果提醒会在紧凑区向下展开，面板打开时放在标题下方，短结果约 6 秒。铃铛保留本次运行的最近 50 条结果。锁屏或息屏期间的新结果在恢复时合并成一条摘要。用户主动打开后定位到发出通知的模块。Windows 开启穿透时沿用顶边、快捷键或托盘唤醒。播完后恢复两侧最新的紧凑指示。

在开发包里打开 `Examples/Transfer`。按「模拟下载」，接着按「推进至 90%」和「完成下载」。卡片先更新进度，通知在原位显示新数值，完成结果排在下一条。整个过程只使用示例数据。可直接阅读 [Swift 源码](../SDK/Examples/Transfer/Module.swift)或 [C# 源码](../windows/Examples/Transfer/Module.cs)。

2.9.0 起可明确指定进度和结果。以下示例在清单中填写 `"minimumHostVersion": "2.9.0"`，声明 `compactNotices`。需要自适应布局时再加 `moduleLayout`。旧的单参数发送方法仍从 2.6.0 起可用。在新版底座上，发送时任一段带进度条即按进度处理，其他消息按结果处理。以下片段应在 UI 线程、模块启用后执行。

### Swift

让模块遵循 `CompactNoticeProviding`，在 `connect(to:)` 里以弱引用保存 `host as? any CompactNoticeDelivery`。

```swift
let ticket = notices?.post(.init(
    left: .init(icon: .download, text: "下载中"),
    right: .init(value: "68%", progress: 0.68)
), kind: .progress)
ticket?.update(side: .right, value: "100%", progress: 1)
notices?.post(.init(right: .init(text: "下载完成")), kind: .result)
```

### C#

实现 `ICompactNoticeProvider`，在 `Activate` 中从当前上下文获取 `ICompactNoticeDelivery`，在 `Deactivate` 中释放引用。

```csharp
var notices = context as ICompactNoticeDelivery;
var ticket = notices?.Post(new CompactNotice(
    Left: new(NoticeIcon.Download, "下载中"),
    Right: new(Value: "68%", Progress: .68)), NoticeKind.Progress);
ticket?.Update(NoticeSide.Right, "100%", 1);
notices?.Post(new CompactNotice(Right: new(Text: "下载完成")), NoticeKind.Result);
```

两段都可以组合图标、文字、数值和进度。物理刘海上的进度提示按指定侧展示，结果在摄像头下方共享一行。图标可选下载、完成、警告、计时和提示。用 `text` 放完整文案，用 `value` 放至少含一位数字、最多 12 个文本元素的单行数值与单位，如 `12 秒`。进度是 0 到 1 之间的有限值。底座负责读屏名称、滚动与减弱动态效果。

每次发送代表一件独立的事。保留返回的句柄，任务进展时更新同一段。更新会保留类型、排队位置和已展示时长。取消用 `cancel()` 或 `Cancel()`。静音、停用和无效输入会让发送返回空值。已播完、已撤回、指定侧为空或更新值无效时，更新返回 `false`。请继续更新卡片，等任务完成或失败时再发一条结果。

普通按钮用 `dev` 点击。想在 `test` 运行期间真正触发通知，给示例副本[加上演练操作](../SDK/skills/notchbase-module-dev/references/notices.md#给示例加可测试的操作)，核对进度和结果共两条。详细字段、侧别、内容校验与静音处理见[通知指南](../SDK/skills/notchbase-module-dev/references/notices.md)。

### 在卡片上打开设置

给可配置模块加一个按钮。在用户点按时调用 Mac 的 `(host as? any ModuleSettingsHost)?.requestSettings()` 或 Windows 的 `(context as IModuleSettingsHost)?.RequestSettings()`。这两个入口使用当前启用实例的上下文，最低版本为 2.9.0。底座只为可见卡片打开自己的设置。清单沿用已有功能列表。请求未获接受时，用户仍可从主设置进入。[接口和示例](../SDK/skills/notchbase-module-dev/references/authoring.md)说明了作用域与生命周期。

在「传输助手」打开「传输设置」，关闭「完成提醒显示文件大小」，模拟一次下载。结束时只显示「下载完成」。点提醒回到卡片，再点面板上的铃铛查看记录。

## 自适应布局

在清单声明 `moduleLayout`，最低宿主为 2.6.0。Swift 遵循 `ModuleLayoutProviding`，C# 实现 `IModuleLayoutProvider`。作者先在 `idealSize(in:)` 或 `IdealSize` 读取可用尺寸，返回理想宽高。然后在 `layoutDidChange` 或 `LayoutDidChange` 按实际分配重排自己的内容。单位为 macOS 点或 Windows DIP。

| 显示位置 | 可用空间与建议 |
| --- | --- |
| 卡片 | 读取 `available` 和可选的 `page` 页面尺寸。传输助手申请 560 × 128。标准宽度下把进度放到文件名下面，空间充足时加上速度和剩余时间。 |
| 紧凑指示 | 按分配宽度选择图标、百分比或进度条。Windows 从 2.7.0 起支持[按内容测量、固定宽度和分组对齐](WINDOWS-MODULES.md#让常驻指示随内容变化)。 |
| 通知和标题 | 按 `side`、`isSplit` 和本条通知的 `noticeID` 申报各段尺寸。连续区域由左右两段共享。展开后进度使用标题余量，结果使用标题下方的横条。 |

用户选择的上限是标准（Mac 约 354、Windows 约 356）、适中（480）或宽敞（600）。同一页共用一个宽度，最终尺寸还受显示器和滚动条影响。理想高度作为最小内容高度的请求，实际内容可以更高。省略的维度采用默认测量，宽高应为有限正数。测量时只读取状态，收到新分配且尺寸变化后再更新视图。用开发工具的 `dev` 试切档位，`test` 会演练三档以及可用宽度为 420 的情况。

传输助手实际拿到的宽度依次是 Mac `354 / 480 / 560 / 420`，Windows `356 / 480 / 560 / 420`。查看[两端的尺寸回调及断点示例](../SDK/skills/notchbase-module-dev/references/layout.md#写进自己的入口类)。

## 安装、调试与发布

1. **导入初版。** 在「设置 → 模块与页面」选择文件，检查标题、平台、版本和作者，安装到指定页面。注意已编入个人版的模块会占用同一标识。
2. **试一次更新。** 改动一个能看见的细节，例如按钮文字，用相同的 ID、署名和更高的版本号（例如 `1.0.1`）重新打包。导入、确认更新，检查开关、页面和顺序。每次安装或更新都需要确认来源。
3. **检查恢复。** 试试停用、退出、重启、再次启用、导入坏文件以及移除。保留旧文件便于回归。需要排查启动问题时参阅[安全模式](INSTALL-MODULES.md#出现问题时)。
4. **分享。** 文件名带上平台和版本。给出目标 NotchBase 版本、系统要求、用途、需要的权限、联网和本地存储说明、移除后保留的数据、试用步骤，以及整个文件的 SHA-256。通过可信渠道提供校验值。

## 运行与兼容性

使用 2.5 的卡片操作入口或 Windows 拖放与快捷操作接口时，选择格式 2。两端的操作示例见 [Mac 编辑器](MODULES.md#接口和生命周期)与 [Windows 卡片投放](WINDOWS-MODULES.md#快捷操作和拖放)。

2.10.1 可直接导入 2.2.2 开发包生成的计数器，已安装的旧包也可以沿用。使用 `ModuleUI` 或 `IModulePresentation` 的新模块请注明需要 2.3.0。Windows 的 `ICompactIndicatorHost` 与 `ModuleSpace.NaturalSize` 要求格式 2 和最低版本 2.7.0。显式通知类型与请求模块设置需要 2.9.0。2.10.0 增加临时工作保护、公开控件和 Windows 的任务与草稿设置接口。升级前后测试见[兼容样本](../Tests/Compatibility/README.md)。

两端共享安装交互、清单字段和版本规则。原生界面分别用 SwiftUI 或 WPF 实现，发布时分别生成 Mac 和 Windows 文件。用匹配目标应用的 SDK 构建，每次更换 SDK 或宿主版本都要检查加载和具体功能。[Swift 库演进说明](https://www.swift.org/blog/library-evolution/)介绍了二进制兼容性的条件。

**请按应用代码的标准审阅模块。** 用户确认前，预览只读取文件和元数据。确认后模块运行在宿主进程里，可以使用应用的权限。模块启动、回调和界面错误可能影响整个应用。署名由作者填写，摘要只用来核对内容。停用时请停止后台工作并解除订阅，完全结束进程后再排查需要卸载旧代码的问题。可参考 [Apple 动态库使用指南](https://developer.apple.com/library/archive/documentation/DeveloperTools/Conceptual/DynamicLibraries/100-Articles/DynamicLibraryUsageGuidelines.html)和 [Microsoft 的 .NET 插件说明](https://learn.microsoft.com/en-us/dotnet/core/tutorials/creating-app-with-plugin-support)。

### 文件约定

使用配套工具生成 UTF-8 JSON 安装文件。旧项目使用格式 1，声明最低应用版本的项目使用格式 2。当前每个文件承载一个平台的一份动态库或托管 DLL，外部依赖要在目标系统或宿主中可用。

| 字段 | 约定 |
| --- | --- |
| `format`、`platform` | 整数 `1` 或 `2`，平台为 `macos-arm64` 或 `windows-x64`。 |
| `minimumHostVersion` | 格式 2 必填，三段数字，从 `2.5.0` 开始。应用在安装前检查最低版本。 |
| `capabilities` | 格式 2 必填，列出实现的 `actions`、`fileDrop`、`textDrop`、`compactNotices` 和 `moduleLayout`，每项写一次。最后两项要求最低版本为 `2.6.0`，应用在加载时核对实现。 |
| `id` | 总长度至多 80 个 ASCII 字节，至少两段，首段 `shared` 留给共享卡片。每段 1 至 63 个字符，用小写字母开头，可包含数字和连字符，结尾为字母或数字，避开 `xn--` 前缀。 |
| `title`、`author`、`summary` | 最长依次为 40、60 和 160 个 Unicode 标量。简介可以为空。使用可见的单行文本，标题与代码声明一致。 |
| `version` | `x.y.z` 三段十进制整数，每段 0 至 65535，去掉多余的前导零。 |
| `sha256`、`payload` | 二进制内容的 64 位小写十六进制 SHA-256，以及其标准 Base64 编码。预览中的整包校验值还覆盖清单。 |

每个平台最多安装 12 个原生模块。单个包上限 12 MiB，二进制上限 8 MiB。请使用打包工具生成的文件，保留完整字段和编码。
