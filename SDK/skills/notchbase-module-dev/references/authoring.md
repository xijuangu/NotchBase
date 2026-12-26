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
| 卡片变宽、进度常驻、完成提醒 | `Examples/Transfer`。Windows 的结构化指示另见 `Windows/Examples/Quota`，使用模拟数据 |

原生模块从标准版的公开接口获得能力。Mac 用 SwiftUI，Windows 用 WPF。共用功能设计、数据约定与标识，两端分别创建项目和发布文件。若目标只有文字模板、世界时钟或网页链接，可选跨平台共享卡片 `.notchmodule`。

## 项目与版本

一次 `init` 生成 `module.json` 和一个入口文件 `Module.swift` 或 `Module.cs`。新建项目以格式 2 为起点。下面是开发包里传输助手的完整项目清单，复制做新模块时同步更换源码身份和清单。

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
- `title`、`author`、`summary` 为单行，最长依次为 40、60、160 个 Unicode 标量。简介可为空。保持与代码元数据一致，Windows 的 `[NotchModule]` 要写相同的 `Summary`。
- `type` 是可无参构造的入口类名。Mac 在入口文件中导入 `NotchBaseSDK` 和 `SwiftUI`，类标注 `@MainActor`。Windows 用 `NotchBase.SDK` 命名空间、公开具体类、公开无参构造函数和完整类型名（含自定义命名空间）。
- `version` 是作品版本，`minimumHostVersion` 是所需 NotchBase 版本。两者写成三段整数，每段 0–65535，去掉多余的前导零。升级保留 `id` 和 `author`，递增 `version`。对已有格式 1 的六字段清单，使用新能力时一起补上最后两项。
- 打包工具负责平台、包格式、载荷和校验字段。项目清单只填上面的字段，保存为 UTF-8。打包后的安装文件上限 12 MiB，其中一个平台的动态库或 DLL 上限 8 MiB。用 `init` 获得起始值，`capabilities` 只填与代码相符的项目，每项一次。

| 功能 | capabilities 项 | Mac | Windows | 最低宿主 |
| --- | --- | --- | --- | --- |
| 快捷操作 | `actions` | `ModuleActionProviding` | `IModuleActionProvider` | 2.5.0 |
| 文件投放 | `fileDrop` | `FileDropReceiving` | `IFileDropReceiver` | 2.5.0 |
| 文字投放 | `textDrop` | `TextDropReceiving` | `ITextDropReceiver` | 2.5.0 |
| 事件提醒 | `compactNotices` | `CompactNoticeProviding` | `ICompactNoticeProvider` | 2.6.0 |
| 明确指定进度或结果 | `compactNotices` | `CompactNoticeDelivery` | `ICompactNoticeDelivery` | 2.9.0 |
| 卡片请求本模块设置 | 沿用模块设置 | `ModuleSettingsHost` | `IModuleSettingsHost` | 2.9.0 |
| 协商尺寸 | `moduleLayout` | `ModuleLayoutProviding` | `IModuleLayoutProvider` | 2.6.0 |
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
- **投放**　Mac 用 `receiveFiles(_ urls: [URL])`、`receiveText(_ text: String)`。Windows 用 `ReceiveFiles(IReadOnlyList<string> paths)`、`ReceiveText(string text)`。接受时返回 `true`，拒绝时返回 `false` 并保持原状态。只处理用户实际投给本卡的内容。先判断类型、数量和大小，大文件在后台处理。
- **Mac 设置**　`ConfigurableModule` 提供 `makeSettingsView()` 和 `restoreDefaults()`。设置可单独打开。用 `ModuleSettingsStore(id, initial: options, defaults: .standard)` 的 `load()` 和 `save(_:)` 保存 `Codable & Equatable` 偏好。业务记录另用含模块 ID 的键，重置偏好时保留记录。参考 `macOS/Examples/Hydration.swift`。
- **Windows 设置**　`IConfigurableModule.CreateSettingsView(context)` 使用随设置视图传入的临时上下文。`Read(key)` 缺失时返回 `null`，`Write(key, value)` 失败恢复原值，写 `null` 删除。每个模块最多 32 项，键和值上限分别为 64 和 4096 个 UTF-16 代码单元。更新紧凑内容用启用时的上下文。参考 `Windows/Examples/Hydration/Hydration.cs`。

偏好适合保存选项。凭据使用系统凭据存储。模块以当前用户权限运行，安装预览中的功能清单描述宿主入口。涉及联网、敏感文件或剪贴板时，向用户说清何时访问、保留什么、怎样清除。分享前换成模拟数据。

## 查错与交付

| 现象 | 先检查 |
| --- | --- |
| 找不到入口或元数据不匹配 | 确认在正确平台目录调用工具。检查 `type`、构造函数、`id`、标题与简介，优先处理第一条编译错误 |
| 编译通过，宿主拒绝加载 | 核对清单和实际接口、平台与最低版本。Mac 在 `test` 或 `dev` 运行时核对身份和能力。Windows 的 `check` 还会读程序集元数据 |
| 没有提醒、界面不随宽度变化 | 逐项核对[通知排查](notices.md#怎样验证)和[布局排查](layout.md#怎样验证)。确认调用发生在本轮启用中 |
| 能打包，无法在当前机器看预览 | 用 `doctor` 检查工具链。WPF 交叉构建可运行 `check` 与 `pack`，`dev` 与 `test` 留给 Windows 桌面 |
| 预览有数据，正式安装后为空 | 预览使用临时配置。到标准版验证重启与升级，检查读写返回值和模块 ID |

`check` 编译，`test` 验证视图、启停和指定的操作，`dev` 试真实交互，`pack` 生成安装文件。只对已经审阅且获准运行的代码使用 `--trust` 或 `-Trust`。将生成的 `.notchplugin` 和同名 `.sha256` 一起交付，附平台、所需版本和试用方法。标准版中双击导入，核对来源与页码。再用同一身份的高版本更新，验证开关、分页和原数据。
