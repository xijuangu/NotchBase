# 原生模块接口与清单

先看[紧凑通知](notices.md)或[尺寸与指示](layout.md)解决具体交互。本文用于决定项目结构、版本、启停与存储。下列路径以解压后的开发包为起点。

## 选择起点

| 想做什么 | 先读哪个文件 |
| --- | --- |
| 从一张空白卡片开始 | 在平台目录用 `init` 同时填写 ID、标题和作者。只传项目目录会生成喝水计数器 |
| 看完整的模块接口 | `macOS/Sources/NotchBaseSDK/ModuleAPI.swift` 或 `Windows/SDK/Module.cs` |
| 做状态、主按钮和进度条 | 同目录的 `ModuleUI.swift` 或 `ModuleUI.cs`。两端都有 metric、status、progress 和 actionButton，C# 方法首字母大写。进度传 0 到 1 的比例，纯图标和数值要有读屏标签 |
| 选择文件并安全地更新数据 | 两端平台目录的 `Examples/LocalStatus`，样本在根目录 `Data/`。刷新失败时区分零值、无数据和上次结果 |
| 到点更新、界面隐藏时省电 | `Examples/FocusLab`。以截止时刻为准，显示时再按需刷新 |
| 收到用户投放，或从菜单执行操作 | `Examples/DropCount` |
| 在 Mac 上保护草稿、清理本机副本和拖出文件 | `macOS/Examples/Draft`与[试用步骤](#在-mac-上保护草稿和拖出文件) |
| 卡片变宽、进度常驻、完成提醒 | `Examples/Transfer`。Windows 的结构化指示另见 `Windows/Examples/Quota`，使用模拟数据 |

原生模块从标准版的公开接口获得能力。Mac 用 SwiftUI，Windows 用 WPF。共用功能设计、数据约定与标识，两端分别创建项目和发布文件。若目标只有文字模板、世界时钟或网页链接，可选跨平台共享卡片 `.notchmodule`。

## 项目与版本

一次 `init` 生成 `module.json` 和一个入口文件 `Module.swift` 或 `Module.cs`。传入标识、标题和署名会生成格式 2 的空白项目。省略这三项会生成格式 1 的喝水计数示例。下面是开发包里传输助手的完整项目清单，复制做新模块时同步更换源码身份和清单。

```json
{
  "id": "org.example.transfer",
  "title": "传输助手",
  "summary": "演示传输进度、紧凑通知和自适应排版",
  "author": "Example",
  "version": "1.1.0",
  "type": "TransferModule",
  "minimumHostVersion": "2.9.0",
  "capabilities": ["compactNotices", "moduleLayout"]
}
```

- `id` 用唯一的反向域名，最多 80 个 ASCII 字符，至少两段。各段以小写字母开头，允许小写字母、数字和中间的短横线，各段最长 63 个字符。避开 `shared` 首段和 `xn--` 前缀。
- `title`、`author`、`summary` 为单行，最长依次为 40、60、160 个 Unicode 标量。简介可为空。去掉首尾空格、零宽连接符和变体选择符。带组合表情的标题被拒绝时，可先用纯文字。保持与代码元数据一致，Windows 的 `[NotchModule]` 要写相同的 `Summary`。
- `type` 是可无参构造的入口类名。Mac 在入口文件中导入 `NotchBaseSDK` 和 `SwiftUI`，类标注 `@MainActor`。Windows 用 `NotchBase.SDK` 命名空间、公开具体类、公开无参构造函数和完整类型名（含自定义命名空间）。
- `version` 是作品版本，`minimumHostVersion` 是所需 NotchBase 版本。两者写成三段整数，每段 0–65535，去掉多余的前导零。升级保留 `id` 和 `author`，递增 `version`。旧版 Mac 的格式 1 已支持快捷操作、文件投放和文字投放。Windows 从 2.5.0 开始支持这三项能力。开发新模块时，用格式 2 明确写出最低版本和能力列表。
- 打包工具负责平台、包格式、载荷和校验字段。项目清单只填上面的字段，保存为 UTF-8。打包后的安装文件上限 12 MiB，其中一个平台的动态库或 DLL 上限 8 MiB。用 `init` 获得起始值，`capabilities` 只填与代码相符的项目，每项一次。

| 功能 | capabilities 项 | Mac | Windows | 格式 2 最低宿主 |
| --- | --- | --- | --- | --- |
| 快捷操作 | `actions` | `ModuleActionProviding` | `IModuleActionProvider` | 2.5.0 |
| 文件投放 | `fileDrop` | `FileDropReceiving` | `IFileDropReceiver` | 2.5.0 |
| 文字投放 | `textDrop` | `TextDropReceiving` | `ITextDropReceiver` | 2.5.0 |
| 事件提醒 | `compactNotices` | `CompactNoticeProviding` | `ICompactNoticeProvider` | 2.6.0 |
| 明确指定进度或结果 | `compactNotices` | `CompactNoticeDelivery` | `ICompactNoticeDelivery` | 2.9.0 |
| 卡片请求本模块设置 | 沿用模块设置 | `ModuleSettingsHost` | `IModuleSettingsHost` | 2.9.0 |
| 协商尺寸 | `moduleLayout` | `ModuleLayoutProviding` | `IModuleLayoutProvider` | 2.6.0 |
| 公开控件、工作保护、任务与草稿 | 沿用原功能声明 | `ModuleLifecycle.swift`、`AdaptiveCardModule`、`ModuleControls.swift` | `ModuleActivity.cs`、`ModuleCardUI.cs`、`ModuleSettingsUI.cs` | 2.10.0 |
| 结构化指示或读取自然尺寸 | 无新增项 | 直接用 SwiftUI 指示 | `ICompactIndicatorHost` 或 `ModuleSpace.NaturalSize` | Windows 2.7.0 |

取各项要求的最高版本。独立设置、普通按钮、可见性回调、简单紧凑文字都无需增加声明。只做这些的格式 2 模块可保留 `"capabilities": []` 和 `"minimumHostVersion": "2.5.0"`。Windows 仅探测 2.7 的类型也要提高最低版本。只读数据文件无需声明 `fileDrop`，接收用户实际拖入的文件才需要它。

## 启用、显示与停用

| 时机 | Mac | Windows |
| --- | --- | --- |
| 入口 | `NotchModule`，实现 `id`、`title`、`icon` 和 `makeExpandedView() -> AnyView` | `INotchModule`，实现 `CreateView(IModuleContext context)`，每次创建新的 `FrameworkElement` |
| 启用 | `activationDidChange(isActive:)`。需要宿主时遵循 `HostedModule`，在 `connect(to:)` 弱引用它 | `Activate(IModuleContext context)`，在这里保存当前上下文，按需取得 `IModulePresentation` |
| 可见性 | `panelVisibilityDidChange(isVisible:)` | 初次读取 `IsVisible`，订阅 `VisibilityChanged` 与需要的 `Resumed` |
| 停用 | `activationDidChange(isActive: false)` | `Deactivate()` |

视图会随页面、预览和显示器重新创建。把共享状态存在模块对象中，视图只负责显示与交互。可见性包含卡片和紧凑指示。隐藏时暂停刷新，保留任务截止时间。停用时取消工作、移除事件监听，释放通知句柄。异步结果回到主线程或 WPF Dispatcher 后，核对本次启用和任务仍有效再更新。测量、视图构造与操作列表读取都可能重复，网络请求和发通知放在独立事件中。

## 操作输入与数据

- **从卡片打开自己的设置**　实现 `ConfigurableModule.makeSettingsView()` 或 `IConfigurableModule.CreateSettingsView(context)`。Mac 同时遵循 `HostedModule`，在 `connect(to:)` 保存弱引用。在用户点击可见卡片的按钮时，在 UI 线程调用 `(host as? any ModuleSettingsHost)?.requestSettings() == true` 或 `(context as IModuleSettingsHost)?.RequestSettings() == true`。发起请求请用当前启用时得到的对象。该能力沿用模块的设置入口，清单只填写实际用到的其他功能。返回真表示已经呈现，保存与取消以设置窗口的实际结果为准。若请求未获接受，用户仍可从「模块与页面」打开设置。Windows 从面板打开的独立窗口有任务栏入口，主设置内打开时沿用子窗口。见两端的 `Examples/Transfer`。
- **快捷操作**　在 `moduleActions` 或 `ModuleActions` 返回当前可用的 `ModuleAction`。用稳定的操作 ID 和唯一标题。两端通用设计建议最多 6 项，Windows 从前 64 项选至多 6 项，ID 和标题上限分别为 80、40 个 UTF-16 代码单元。操作在视图生成之前也能被调用。
- **Mac 键盘输入**　卡片按钮通过 `@Environment(ModuleAction.perform)` 调用 `perform("edit")`。在注册的 `edit` 回调内同步调用 `host?.presentEditor(title:content:)`，失败保留草稿，结束用 `dismissEditor()`。完整接线见开发包根目录 README 的「在 Mac 的卡片上输入文字」。
- **投放**　Mac 用 `receiveFiles(_ urls: [URL])`、`receiveText(_ text: String)`。Windows 用 `ReceiveFiles(IReadOnlyList<string> paths)`、`ReceiveText(string text)`。接受时返回 `true`，拒绝时返回 `false` 并保持原状态。只处理用户实际投给本卡的内容。先判断类型、数量和大小，大文件在后台处理。两端优先处理文件，纯文字须有可见内容且 UTF-8 长度至多 64 KiB。Mac 接收单项文字，同页有多个接收方时先确认顶部的模块名称。Windows 只投给鼠标下的目标卡片，每次最多 128 个本地文件或文件夹，选择原路径并避开链接和网络位置。
- **Swift 6 排错**　模块的 `id` 可用稳定的 `let` 常量。Swift 6.3.3 在优化编译时若出现 `SmallVector unable to grow` 和 `IRGenRequest`，检查 `Picker` 的 `Binding`。两个分页示例中，把 `set: model.setPageSize` 改为显式闭包 `set: { model.setPageSize($0) }` 后都能正常编译。其他编译器异常可先用最短视图定位。
- **Mac 设置**　`ConfigurableModule` 提供 `makeSettingsView()` 和 `restoreDefaults()`。设置可单独打开。用 `ModuleSettingsStore(id, initial: options, defaults: .standard)` 的 `load()` 和 `save(_:)` 保存 `Codable & Equatable` 偏好。业务记录另用含模块 ID 的键，重置偏好时保留记录。参考 `macOS/Examples/Hydration.swift`。
- **Windows 设置**　`IConfigurableModule.CreateSettingsView(context)` 使用随设置视图传入的临时上下文。`Read(key)` 缺失时返回 `null`，`Write(key, value)` 失败恢复原值，写 `null` 删除。每个模块最多 32 项，键和值上限分别为 64 和 4096 个 UTF-16 代码单元。更新紧凑内容用启用时的上下文。参考 `Windows/Examples/Hydration/Hydration.cs`。

偏好适合保存选项。凭据使用系统凭据存储。模块以当前用户权限运行，安装预览中的功能清单描述宿主入口。涉及联网、敏感文件或剪贴板时，向用户说清何时访问、保留什么、怎样清除。分享前换成模拟数据。

## 按功能拆分源码

开发包从 2.10.0 起支持在 `module.json` 中显式列出 `sources`。Mac 参考 `Examples/Pages` 的 `["Module.swift", "ListCard.swift"]`，Windows 参考同名示例的 `["Module.cs", "Checklist.cs"]`。列全入口和辅助文件，提交前审阅全部源码。省略时仍只编译原入口文件。这个字段只供开发工具选择源文件，最低宿主取决于调用的 SDK。

项目目录可以包含中文和空格。源码与 `module.json` 放在同一层，文件名按忽略大小写的方式去重。

- **Mac**　用 `.swift` 结尾的普通文件，首字符避开点号。中文文件名也可以使用。
- **Windows**　列出 `Module.cs` 和所有辅助文件，共 1 至 128 个。文件名含 `.cs` 最多 128 个字符，以英文字母或数字开头，其余可用英文字母、数字、短横线、下划线和单个点号。避开 Windows 保留名（如 `NUL.cs`）。遇到 `sources[1]` 的命名提示时，检查第二项，将文件和清单里的名字一起改成 `TaskList.cs` 这样的名称。

Mac 的 `AdaptiveCardModule` 可让 SwiftUI 使用分配的卡片宽度，清单声明 `moduleLayout`。按需要采用 `CompactSummary`、`NotchButton`、`IconButton` 和 `IslandMotion` 等公开控件与动效。分页末尾不足一页时，保留操作按钮所在行的位置。用 `python3 module.py test Examples/Pages --trust` 检查分配尺寸，再在预览中实际翻页。

## 保存和验证分页清单

两端的 `Examples/Pages` 使用同一个标识和操作名。卡片内的分页由模块管理。用稳定的条目标识或位置处理同名任务，在可用宽度下保留翻页和新增按钮。Windows 每个 WPF 元素只能挂在一个父容器上，单页和多页可共用一个页脚，切换可见性即可。给勾选、悬停、键盘焦点提供清晰的视觉反馈和读屏名称。

- **先保存再提示**　计算候选列表，将勾选状态和「本批已提醒」一起写入。写入成功后刷新读数并发送一次结果。失败时保留原列表和待输入内容，允许重试。取消后再勾完、刷新、停用和重开都沿用本批标记。新增任务开启下一批。
- **Mac**　`Examples/Pages` 以模块标识隔离任务快照，使用 `ModuleSettingsStore` 分开保存每页项数等偏好。重置偏好时保留业务数据。
- **Windows**　在启用时取得 `IModuleListStorage`。`ReadList` 读取快照，`WriteList` 整表替换，传空列表删除，返回 `false` 时保留原值。每个模块最多 `MaxLists` 个非空列表（32），每个键最多 `MaxKeyLength` 个 UTF-16 代码单元（64），每项最多 `MaxItemLength` 个（32,767）。键应有可见内容。每项使用合法 UTF-16，避免从表情符号中间截断。列表条数由容量决定，所有模块共用 8 MiB 的序列化配置空间，包含 JSON 转义、布局和其他设置。64 KiB 的 UTF-8 投放限制另计。开发包 2.10.1 提供这些常量，最低宿主仍可用 2.10.0。
- **验收**　按[分组清单](../../../README.md#试用分组清单)的命令演练两行，再用多于一页的内容实测。示例自行限制 100 项、每项 200 个 UTF-16 代码单元。测试 101 项或单项 201 个英文字母时，应能看到提示并保留原值。分别核对已完成、静音、重开、清空与取消。Windows 预览写入留在内存，安装过程中的写入随安装一起提交。

## 在 Mac 上构建 Windows 模块

在解压后的开发包根目录，使用与 .NET 10 SDK 匹配的 `Microsoft.WindowsDesktop.App.Ref`。`NUGET_PACKAGES` 指向包含 `microsoft.windowsdesktop.app.ref` 的上级目录，默认路径为 `~/.nuget/packages`。参考包的补丁版本要与 `doctor` 输出一致。用 PowerShell 7 调用包内的同一套工具，保留清单、源码位置和校验值检查。

```sh
pwsh -NoProfile -File Windows/Module.ps1 doctor
pwsh -NoProfile -File Windows/Module.ps1 init ../MyCard -Id dev.example.today -Title 今日 -Author Example
pwsh -NoProfile -File Windows/Module.ps1 check ../MyCard
pwsh -NoProfile -File Windows/Module.ps1 pack ../MyCard
```

已有项目可跳过 `init`。若 WPF 与 SDK 的名称冲突，写出类型名，例如 `button.Foreground = ModuleCardUI.Panel`。把同一份源码和开发包带到 Windows，再运行 `test`、`dev` 并导入标准版。只有 .NET 命令行时，可以先读接口和写源码，等 PowerShell 就绪再构建。

## 在 Windows 上处理持续任务

以 `Examples/Session` 为起点。以下可选接口从 2.10.0 起提供。用 `.\Module.ps1 test Examples/Session -Trust -InvokeAction task-6,start,stop` 走通一次操作，在标准版核对设置、紧凑状态和重启。只在当前启用期内持有上下文，在停用时退订并取消计时。

| 场景 | 用法 |
| --- | --- |
| 计时与唤醒 | 读 `IModuleActivity.Milliseconds` 计算本次运行的相对截止时间。用 `Returning` 与 `IModulePresentation.Resumed` 补查到期时间，同一任务只发一次结果。跨重启的任务另存可恢复的时间。 |
| 紧凑内容 | `ICompactViewProvider.CreateCompactView(paired)` 每次返回新视图，按单侧或双侧排版。用 `SetCompactPriority` 建议自动模式的显示顺序。点击、跳转及手动选择交给底座。 |
| 快捷操作及对话框 | `IExtendedModuleActions` 声明 `actions`，最多八项，单项可用 `SingleAction`。从卡片调用 `IModuleInteraction` 打开菜单或系统选择器。布局结构改变时调用 `RefreshCard()`，倒计时就地更新。 |
| 数据与设置 | 用 `IModuleListStorage` 读写模块的字符串列表并检查保存结果。`IDraftSettingsModule` 在 `CreateSettingsView` 接收的草稿上下文中写入，按需设置 `IModuleSettingsDraft.CanSave`，重置时按 `RestoringDefaults` 填写当前表单默认值。保存后用 `SettingsChanged` 刷新卡片。可复用 `ModuleSettingsUI` 和 `ModuleCardUI`。前者用 `ModuleSettingsUI.Tone.Muted` 等枚举指定颜色，用 `ModuleSettingsUI.ButtonStyle.Primary` 等枚举设置按钮样式。 |
| 离开与提醒 | 有未完成操作时用 `IModuleWithPendingWork.PendingWorkWarning` 说明影响，空闲时返回 `null`。需要额外的 Windows 系统通知时用 `SystemNotificationAttribute` 声明开关，再通过 `ISystemNotificationHost` 发送。开关默认关闭，模块内的结果提醒仍用[紧凑通知](notices.md)。 |

### 让计时跨重启并只提醒一次

把 `Examples/Session` 的生命周期、`Examples/FocusLab` 的定时和[结果提醒](notices.md)组合起来。启动、暂停、恢复、清零和跨过目标时各保存一次，避免每秒写入。记录本轮标识、已用时间、运行状态、UTC 时间锚点和本轮是否已提醒。运行期间用单调时间算增量。重启时仅在运行中且约定计入离线时间的情况下，补上从上一个锚点到当前的非负差值。恢复后重设锚点，避免重复累计。

让定时器、`Returning` 和 `Resumed` 经过同一个到期检查。首次达标时更新状态并保存，再发结果提醒，静音时也保留已达标状态。写入失败要提示用户，明确哪些状态只在本次有效。切换可见性时调整界面刷新频率，隐藏时保留到期检查。用 `test` 核对操作和启停，再在标准版核对暂停重开、运行中重开、到期后反复唤醒。

## 在 Mac 上保护草稿和拖出文件

从 `macOS` 目录运行 `python3 module.py check Examples/Draft`。读过代码后用 `python3 module.py test Examples/Draft --trust --action edit` 检查编辑入口，再用 `python3 module.py dev Examples/Draft --trust` 试用。这个项目声明 `"minimumHostVersion": "2.10.0"` 和 `"capabilities": ["actions", "fileDrop"]`。下面的可选协议和工具也要求 2.10.0，沿用原有功能声明。

1. 打开「编辑便笺」，输入一行合成文字。点关闭按钮，取消放弃后仍能继续编辑。用 ⌘S 保存。切换到紧凑区再展开，卡片会从「已保存」恢复为字符数。预览使用临时配置。
2. 用 `python3 module.py pack Examples/Draft` 打包，在标准版导入。输入文字，分别尝试停用和退出，取消后继续编辑。保存后重新启动，核对文字。打开预览开关，再恢复默认设置，文字仍应保留。
3. 将便笺排在本页其他文件接收模块之前。拖入一个临时文件，按住卡片上的附件名称向其他应用拖动。取消时显示「已取消拖出」。移动原件后再拖，卡片会提示重新拖入。附件只在内存中保留到退出应用。
4. 把 `module.json` 的 `version` 改成 `1.1.0`，重新打包。分别在启用和停用时尝试更新，核对两次都提示处理临时附件。重新启用后，点卡片上的「移除附件」，再导入新版。已保存的便笺和原文件都应保留。
5. 在模块已加载时确认移除，再导入检查便笺已清空、原文件仍在。安全模式和停用后重启的模块只有安装信息，宿主不会为移除而执行模块代码。请向使用者说明这时可能保留的副本及其位置。

| 要处理的情况 | 公开入口与行为 |
| --- | --- |
| 只在离开页面时清除反馈 | 遵循 `PageExitObserving`，在 `pageDidClose()` 清除反馈。页内滚动隐藏卡片时保留撤销机会，停用时另在 `activationDidChange(isActive: false)` 清理会话。 |
| 保护未完成的工作 | `ModuleWithTemporaryWork` 的 `disableWarning`、`quitWarning`、`editorCloseWarning` 分别说明停用、退出和关闭编辑器的后果。没有风险时返回 `nil`。宿主负责确认。主动调用 `dismissEditor()` 会直接关闭窗口，保存失败时应继续显示编辑器。 |
| 保留停用后仍在内存中的内容 | 更新或重新安装会替换实例。用 `ModuleWithTemporaryWork.replacementWarning` 说明如何保存或清空临时内容。宿主会保留旧版，用户处理后可重新导入。默认返回 `nil`，不影响已有的编辑器和停用提醒。 |
| 分离偏好和恢复数据 | `ShelfSnapshot(id)` 用明文 plist 保存字符串数组，默认位于 `~/Library/Application Support/NotchBase/Shelves/<模块标识>.plist`，上限 8 MiB。使用自己的稳定标识。读取失败时保留旧文件并提供重试。传入空数组会删除副本。 |
| 说明重置和移除的影响 | `ShelfRestoring.resetDescription` 说明 `ConfigurableModule.restoreDefaults()` 的效果，`removalDescription` 说明清理范围。用户确认移除后，`discardRestoredContent()` 只清理本模块的副本。失败返回 `false` 保留安装。更新、停用与退出时不会调用此方法。 |
| 向其他应用拖出本机文件 | 用 `FileDragHandle` 覆盖 SwiftUI 文件行。批量拖出前会检查所有文件，`onMissingFile` 返回首个缺失项。只在 `onCompletion` 的 `copied` 为真时移出列表，保留原件。 |

## 查错与交付

**功能声明**　2.10.1 的 `check` 和 `pack` 根据入口实际实现核对清单，无需运行模块。按错误提示修改 `capabilities` 和最低版本，例如 `DropCount` 需要 `["actions", "fileDrop", "textDrop"]`。Windows 无法从当前 DLL 判断外部基类提供的全部接口时，会保留待确认的声明，继续用 `test` 和标准版核对。

**Windows 工具**　在解压后的 `Windows` 下用 PowerShell 5.1 或 7 运行。便携 .NET 的 `DOTNET_ROOT` 和 `PATH` 改动仅放在本次会话。在同一窗口依次运行下面的命令。项目路径带空格时加引号。多个动作作为 PowerShell 数组传入。

```powershell
.\Module.ps1 doctor
.\Module.ps1 check .\Examples\Pages
$actions = @('complete', 'complete', 'clear')
.\Module.ps1 test .\Examples\Pages -Trust -Drop text -InvokeAction $actions
```

`doctor` 核对环境，`check` 定位编译和清单问题。`dev` 和 `test` 都会检查预览退出码。非零退出时先看前一条模块错误。退出码为零时，`dev` 还会确认窗口已显示首帧，`test` 则会确认生命周期测试已完成。缺少相应记录时，检查启动或生命周期回调是否提前结束了进程。报告时分列原版、修订版和复测结果。

| 现象 | 先检查 |
| --- | --- |
| 找不到入口或元数据不匹配 | 确认在正确平台目录调用工具。检查 `type`、构造函数、`id`、标题与简介，优先处理第一条编译错误 |
| 编译通过，宿主拒绝加载 | 核对清单和实际接口、平台与最低版本。Mac 在 `test` 或 `dev` 运行时核对身份和能力。Windows 的 `check` 还会读程序集元数据 |
| 没有提醒、界面不随宽度变化 | 逐项核对[通知排查](notices.md#怎样验证)和[布局排查](layout.md#怎样验证)。确认调用发生在本轮启用中 |
| 能打包，无法在当前机器看预览 | 用 `doctor` 检查工具链。WPF 交叉构建可运行 `check` 与 `pack`，`dev` 与 `test` 留给 Windows 桌面 |
| 预览有数据，正式安装后为空 | 预览使用临时配置。到标准版验证重启与升级，检查读写返回值和模块 ID |

`check` 编译，`test` 验证视图、启停和指定的操作，`dev` 试真实交互，`pack` 生成安装文件。只对已经审阅且获准运行的代码使用 `--trust` 或 `-Trust`。将生成的 `.notchplugin` 和同名 `.sha256` 一起交付，附平台、所需版本和试用方法。标准版中双击导入，核对来源与页码。再用同一身份的高版本更新，验证开关、分页和原数据。
