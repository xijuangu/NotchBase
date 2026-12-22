# 给 NotchBase 做一个可安装的模块

[首页](../README.md) · [只想安装别人发来的文件](INSTALL-MODULES.md) · [Swift SDK](MODULES.md) · [Windows SDK](WINDOWS-MODULES.md)

**编译一次自己的模块，双击就能在标准版里试用。** 下载 [NotchBase 2.2.2 模块开发包](https://github.com/xijuangu/NotchBase/releases/download/v2.2.2/NotchBase-v2.2.2-ModuleKit.zip)（[SHA-256](https://github.com/xijuangu/NotchBase/releases/download/v2.2.2/NotchBase-v2.2.2-ModuleKit.zip.sha256)），解压后选择 `macOS` 或 `Windows` 目录。里面有完整的「随手计数」、SDK 源码和打包工具。使用者收到单个 `.notchplugin` 文件，就能直接导入已安装的 NotchBase。

如果想让两端直接打开同一份时钟、文字模板或网页列表，可以[用纯文本写一张共享卡片](INSTALL-MODULES.md#自己写一张卡片)。下面的示例适合需要交互、状态或独立设置的工具。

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

## 安装、调试与发布

1. **导入初版。** 在「设置 → 模块与页面」选择文件，检查标题、平台、版本和作者，安装到指定页面。注意已编入个人版的模块会占用同一标识。
2. **试一次更新。** 改动一个能看见的细节，例如按钮文字，用相同的 ID、署名和更高的版本号（例如 `1.0.1`）重新打包。导入、确认更新，检查开关、页面和顺序。每次安装或更新都需要确认来源。
3. **检查恢复。** 试试停用、退出、重启、再次启用、导入坏文件以及移除。保留旧文件便于回归。需要排查启动问题时参阅[安全模式](INSTALL-MODULES.md#出现问题时)。
4. **分享。** 文件名带上平台和版本。给出目标 NotchBase 版本、系统要求、用途、需要的权限、联网和本地存储说明、移除后保留的数据、试用步骤，以及整个文件的 SHA-256。通过可信渠道提供校验值。

## 运行与兼容性

两端共享安装交互、清单字段和版本规则。原生界面分别用 SwiftUI 或 WPF 实现，发布时分别生成 Mac 和 Windows 文件。用匹配目标应用的 SDK 构建，每次更换 SDK 或宿主版本都要检查加载和具体功能。[Swift 库演进说明](https://www.swift.org/blog/library-evolution/)介绍了二进制兼容性的条件。

**请按应用代码的标准审阅模块。** 用户确认前，预览只读取文件和元数据。确认后模块运行在宿主进程里，可以使用应用的权限。模块启动、回调和界面错误可能影响整个应用。署名由作者填写，摘要只用来核对内容。停用时请停止后台工作并解除订阅，完全结束进程后再排查需要卸载旧代码的问题。可参考 [Apple 动态库使用指南](https://developer.apple.com/library/archive/documentation/DeveloperTools/Conceptual/DynamicLibraries/100-Articles/DynamicLibraryUsageGuidelines.html)和 [Microsoft 的 .NET 插件说明](https://learn.microsoft.com/en-us/dotnet/core/tutorials/creating-app-with-plugin-support)。

### 文件约定

工具生成一个 UTF-8 JSON 文件，格式版本为 1。建议直接使用配套工具生成。当前每个文件承载一个平台的一份动态库或托管 DLL，外部依赖要在目标系统或宿主中可用。

| 字段 | 约定 |
| --- | --- |
| `format`、`platform` | 整数 `1`，平台为 `macos-arm64` 或 `windows-x64`。 |
| `id` | 总长度至多 80 个 ASCII 字节，至少两段，首段 `shared` 留给共享卡片。每段 1 至 63 个字符，用小写字母开头，可包含数字和连字符，结尾为字母或数字，避开 `xn--` 前缀。 |
| `title`、`author`、`summary` | 最长依次为 40、60 和 160 个 Unicode 标量。简介可以为空。使用可见的单行文本，标题与代码声明一致。 |
| `version` | `x.y.z` 三段十进制整数，每段 0 至 65535，去掉多余的前导零。 |
| `sha256`、`payload` | 二进制内容的 64 位小写十六进制 SHA-256，以及其标准 Base64 编码。预览中的整包校验值还覆盖清单。 |

每个平台最多安装 12 个原生模块。单个包上限 12 MiB，二进制上限 8 MiB。请使用打包工具生成的文件，保留完整字段和编码。
