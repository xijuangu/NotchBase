# 官方模块的独立构建与验收

新增或重写的官方模块（含随附模块）只依赖 [Swift SDK](../SDK/Sources/NotchBaseSDK)、[Windows SDK](../windows/SDK) 中的公开接口和平台公开接口。外部作者拿到同一份模块源码与解压的 Module Kit，应能独立构建并复现相同交互。是否另发独立包由发布计划决定。见[决策 0009](adr/0009-public-sdk-first.md)。

## 遇到能力缺口

1. 用[独立项目](NATIVE-MODULES.md#从独立开发包开始)和合成数据，记录在标准版中做了什么、期望看到什么、哪个公开入口无法实现。先保留这个失败用例。
2. 在 SDK 增加可选能力，底座为所有模块提供同一入口并检查当前来源。保留已发布协议和旧包格式。需要新能力的模块声明最低版本及相应功能，兼容旧宿主的模块演示能力缺失时的行为。
3. 将外装示例、清单及说明放入开发包。重新打包解压，从示例构建并实际导入标准版。运行 `python3 Tests/Compatibility/verify.py` 核对[旧包原件](../Tests/Compatibility/README.md)，另按[跨版本步骤](../Tests/Compatibility/README.md#跨版本交接)验证旧包在新宿主运行、新包在最低兼容版本运行、版本不足时保留原安装。核对升级前后的设置、位置、停用和重启恢复。
4. 以上通过后再接入官方模块。底座统一负责授权、窗口、通知呈现和来源跳转。模块通过公开接口提交自己的内容。评审时检查直接引用、动态查找、仅随附版可走的编译分支、共享底座私有存储及按模块标识开放的专用交互。登记分发来源和升级路径的规则见 [0007](adr/0007-bundled-native-packages.md)。

## 在仓库根目录复验

提交评审时，先附上外装示例、最低版本、兼容结果与作者指南，再附官方模块使用相同接口的验证。并行开发的分支按这个顺序集成。把经过整体验收的同一份源码作为合并和打包的依据。

按平台选一列。Mac 使用 Apple 芯片、macOS 14 及 Swift 6。Windows 使用 .NET 10 SDK 和 WPF 引用包，已备好引用包的 Mac 也可交叉编译。Windows 上可将 `python3` 换成 `python`。

| 目标 | Mac | Windows |
| --- | --- | --- |
| 构建全部已登记模块 | `python3 scripts/check_bundled_modules.py macos` | `python scripts/check_bundled_modules.py windows` |
| 单独试验一个项目 | `python3 scripts/check_bundled_modules.py macos --project SDK/Examples/Transfer` | `python scripts/check_bundled_modules.py windows --project windows/Examples/Transfer` |
| 核对官方模块、外装示例及宿主依赖反例 | `python3 Tests/BundledModuleChecks.py macos` | `python Tests/BundledModuleChecks.py windows` |

脚本默认按当前 `VERSION` 在 `build/checks` 生成开发包。已有同版本发布包时，在构建命令后加 `--archive` 和 ZIP 路径，将原名的 `.zip.sha256` 文件放在旁边。脚本会运行包内工具，请先确认来源可信。

检查会核对摘要与内容，再为每个模块单独解压到空目录。Mac 通过包内 `build_plugin.sh` 编译和签名。Windows 用干净的 WPF 项目只引用包内 SDK，另行编译包内打包工具。打包工具和预览器所需的底座代码不参与模块编译。检查完成后清理临时产物，保留原有发布目录。全程无需启动模块或连接账户。

**新增项目**　在独立目录放置 `module.json` 和全部模块源码。用上表的 `--project` 指向该目录。脚本递归收集 Swift 或 C# 文件，跳过生成目录 `bin`、`obj`、`.build`。Swift 文件名应唯一。将同一源码目录相对仓库根目录的路径加入[构建脚本](../scripts/check_bundled_modules.py)中对应平台的 `BUNDLED` 列表，更新下方清单。当模块或 SDK 实现变动时，`python3 scripts/check.py --plan` 会列出对应平台的独立构建。普通 Markdown 只做轻量检查，随包说明另核对开发包。

**核对证据**　两端均应输出 `PASS dev.notchbase.ai-quota`。回归检查还会先构建公开的「传输助手」，再向同一项目的子目录添加引用 Mac 的 `ModuleRegistry` 或 Windows 的 `NotchBase.Core.Workspace` 的文件。只有编译器指明该文件和缺失依赖时，反例才通过。构建通过后，仍需在对应平台[验证安装与恢复](RELEASING.md#ai-额度)。提交时分开记录开发包版本和摘要、构建结果、实际操作及待验项。

## 现有随附模块

以 2.8.1 标准版为基线。两端的 AI 额度已经走公开接口。其余九项只为保留现有行为和升级数据继续使用旧路径。新增能力同样遵守上面的顺序。旧标识保留在用户的布局、偏好和安装记录里。迁移为原生独立包时，需要按反向域名规则确定标识并演练旧数据映射，避免丢失设置或出现两张卡片。

### Mac 七项

来源见[基础模块](../Sources/NotchBase/BuiltIn/BuiltInModules.swift)和[扩展模块](../Sources/NotchBase/Extras/ExtraModules.swift)。六个旧模块共用了底座内部的 `AdaptiveCardModule` 及界面控件。迁移时用公开的 `ModuleLayoutProviding`、`ModuleUI` 或 SwiftUI 实现相同布局。其余缺口由 [#62](https://github.com/xijuangu/NotchBase/issues/62) 逐项跟踪。

| 模块与标识 | 已有公开能力 | 旧版依赖及迁移验收 |
| --- | --- | --- |
| [CPU 与内存](../Sources/NotchBase/SystemMonitor/SystemMonitorModule.swift) `system-monitor` | 可见性、设置、快捷操作、紧凑视图，系统采样接口 | 将采样器随模块编译，替换底座的日志、设置控件和动效。核对隐藏停采与重新显示后的第一轮读数。 |
| [文件中转](../Sources/NotchBase/FileShelf/FileShelfModule.swift) `file-shelf` | 文件投放、选择操作、临时展开和设置 | 拆出 `FileTransfer`、拖出反馈和 `ShelfSnapshot`。补齐移除清理、保存失败时的停用和退出确认。核对取消拖出、重启恢复与原件保留。 |
| [文字暂存](../Sources/NotchBase/TextShelf/TextShelfModule.swift) `text-shelf` | 文字投放、快捷操作、编辑窗口和设置 | `ShelfRestoring`、`PageExitObserving` 和草稿保护仍由底座提供。补齐页面退出与关闭确认，验证滚动隐藏、切页、撤销、移除和重启。 |
| [专注计时](../Sources/NotchBase/FocusTimer/FocusTimerModule.swift) `focus-timer` | 设置、快捷操作、紧凑指示及通知，系统单调时钟 | `ModuleWithTemporaryWork` 负责停用和退出提示。补齐未完成工作确认，保留旧时长，验证暂停、休眠后到期及结果只发一次。 |
| [常用入口](../Sources/NotchBase/QuickAccess/QuickAccessModule.swift) `quick-access` | 快捷操作、临时展开、设置和系统文件选择、打开接口 | 替换 `CompactSummary` 等控件，迁移旧终端偏好和入口列表。核对缺失路径、重排和菜单操作仍指向原项。 |
| [日历日程](../Sources/NotchBase/Calendar/CalendarModule.swift) `calendar` | EventKit、编辑窗口、快捷操作、临时展开和设置 | 编辑器关闭、停用和退出仍通过内部协议确认草稿。保留权限说明，验证拒绝授权、取消关闭与保存失败后继续编辑。 |
| [AI 额度](../Sources/NotchBase/AIQuota) `dev.notchbase.ai-quota` | 设置、编辑器、快捷操作、通知、布局及紧凑视图 | 已独立构建。沿用[现有多文件打包入口](../scripts/package_ai_quota.sh)，最低宿主 2.6.0。核对两种来源切换、重启和账户入口。 |

### Windows 四项

前三项由 [Workspace](../windows/Core/Workspace.cs) 登记，[面板](../windows/NotchBase/Panel/LiveCards.cs)和[设置](../windows/NotchBase/Settings/ModulePreferences.xaml.cs)按标识选择实现。AI 额度由 [DesktopHost](../windows/NotchBase/DesktopHost.cs) 通过扩展目录登记。旧模块迁移由 [#63](https://github.com/xijuangu/NotchBase/issues/63) 跟踪。

| 模块与标识 | 可用的公开能力 | 旧版依赖及迁移验收 |
| --- | --- | --- |
| CPU 与内存 `system-monitor` | `IModulePresentation` 可见性和唤醒、紧凑指示、布局、设置 | 面板直接驱动[采样器](../windows/NotchBase/SystemMonitor/Sampling.cs)和两组图标、读数及高负载颜色。外装示例先验证单个指示能否容纳这两组数据，迁移时用平台公开接口采样，核对逐核心数据与隐藏停采。 |
| 专注计时 `focus-timer` | 唤醒回调、紧凑指示、通知、快捷操作和设置 | `DesktopHost` 直接驱动倒计时、时长编辑、系统通知及退出确认。先验证外装模块的到期唤醒、未完成工作确认和系统提醒，迁移后检查休眠恢复与重复提醒。 |
| 常用入口 `quick-access` | `IModuleActionProvider`、设置、紧凑指示和系统文件选择、启动接口 | [原托盘菜单](../windows/NotchBase/DesktopActions.cs)可显示六个入口和两个添加命令。SDK 每个模块最多提供六项操作。先用外装示例复现，再迁移路径列表，核对多选、长路径、顺序和失效反馈。 |
| [AI 额度](../windows/NotchBase/AIQuota) `dev.notchbase.ai-quota` | 模块上下文、可见性、唤醒、设置、通知、紧凑指示和布局 | [独立包 1.2.0](../windows/Modules/AIQuota/module.json)通过 `IModuleSettingsHost` 打开添加与管理账户窗口，最低宿主 2.9.0。1.1.0 在 2.7.0 仍能安装。通过[旧版交接](../Tests/Compatibility/README.md#ai-额度的最早可安装版本)验证版本提示、原始审批和配置保留。 |
