# 架构与决策

[首页](../README.md) · [编写模块](MODULES.md) · [显示器](DISPLAYS.md) · [测试与发布](RELEASING.md)

NotchBase 在所有屏幕间共用一组模块，同一时间显示一个面板。宿主管理窗口、指针、动画和投放。换页或隐藏时可以丢弃视图，数据由模块和宿主持有。

## 跨平台边界

两个客户端各用系统原生窗口。Mac 沿用 SwiftUI、AppKit 和 DynamicNotchKit 的动画、刘海几何与日历授权。Windows 采用 .NET 10、WPF 和 Win32，直接接入系统托盘、前台窗口与显示器缩放。两端都随附 CPU 与内存、专注计时、常用入口和 AI 额度。macOS 另有文件中转、文字暂存和日历日程。

| 可以共用的部分 | 实现与验证 |
| --- | --- |
| 共享卡片 | 同一份 UTF-8 JSON 只描述时钟、复制文字和 HTTPS 链接。[格式用例](../Tests/Contracts/cards.json) 和[三个示例](../Examples/SharedCards)由两端读取。[Mac 导出文件](../Tests/Contracts/MacExport.notchmodule)交给 Windows 解析，Windows 安装、升级后导出的实际文件交给 [Swift 读取器](../Tests/WindowsExportChecks.swift)复核。 |
| 原生模块 | [能力扩展决策](adr/0001-native-module-capabilities.md)保留格式 1 和原有入口。[格式 2](adr/0002-module-requirements.md)提供最低宿主版本和模块功能声明。两端共享[只读结果样本](../Tests/Contracts/local-status.json)和升级场景，分别加载 Swift 动态库与 .NET 程序集。 |
| 交互规则 | 对照[验收清单](RELEASING.md#人工验收与发布)，保持预览、收起保护、确认导入和计时重置的行为一致。指针坐标、窗口与系统服务在各端实现。 |
| 版本和分发 | [VERSION](../VERSION) 统一两端版本号。CI 分开构建标准版、验证 SDK 与个人版示例，公开下载包含两份标准应用、独立开发包及各自的校验文件。 |

共享卡片通过文件传递。开关、页码、暂存和模块数据保留在各自设备。需要运行代码时，按平台选择 [Swift SDK](MODULES.md) 或 [Windows C# SDK](WINDOWS-MODULES.md)，生成对应平台的 [`.notchplugin`](NATIVE-MODULES.md) 文件，经用户确认后加载。

## 通知与布局

在 [Swift](../SDK/Sources/NotchBaseSDK/CompactNotice.swift) 和 [C#](../windows/SDK/CompactNotice.cs) 中，模块分别通过可选接口提交通知。宿主根据当前启用实例绑定来源，核对总开关和静音偏好。[Mac 队列](../Sources/NotchBase/Modules/NoticeQueue.swift)与 [Windows 队列](../windows/NotchBase/Panel/NoticeQueue.cs)各自使用单调时钟。条目只保存来源、标识和内容，等待项按标识更新。停用按来源撤回，退出时释放队列。

实际可读时开始计时，进度显示约 3 秒，结果约 6 秒。长消息根据字宽计算时长。暂停时保留已读位置，恢复后等待可读窗口。面板展开与收起时沿用同一标识。用户主动打开来源后，按当前页码与模块位置滚动到卡片。[内容与播放决策](adr/0004-compact-notification-content.md)定义组合方式。[展示与已读决策](adr/0008-notice-receipts.md)补充了最近 50 条结果、返回摘要与暂停规则。锁屏与息屏按原因分别解除，汇总使用独立标识，保留被暂停条目的阅读进度。界面通过来源标识与本次启用状态核对可跳转目标。

所有官方模块均能从[独立开发包](SDK-PARITY.md)构建。底座统一处理设置窗口和提醒展示。公开能力缺口先通过独立模块复现和补齐，随后再在官方模块中使用。见[公开 SDK 优先](adr/0009-public-sdk-first.md)。

页面测量只考虑当前页启用的卡片。可用宽度受用户档位、屏幕、滚动条和卡片边距约束。取最宽的有效请求后统一分配宽度，再测自然高度。紧凑指示、通知和标题各自使用独立约束，开发工具与客户端共用同一套通知排版。参考[尺寸协商决策](adr/0005-module-layout.md)、[Swift 定义](../SDK/Sources/NotchBaseSDK/ModuleLayout.swift)和 [C# 定义](../windows/SDK/ModuleLayout.cs)。

Windows 客户端和独立预览通过 [IndicatorLine 与 IndicatorStrip](../windows/NotchBase/Panel/IndicatorLine.cs) 测量和排列紧凑指示。模块提交完整状态。宿主在下一帧处理可见入口的变化，原位更新按钮、分隔线和外框。通知结束时读取各模块最新状态。接口与版本规则见[紧凑指示决策](adr/0006-windows-indicators.md)。

## Windows 宿主

[旧配置迁移](../windows/Core/ModuleMigration.cs)将原有监控、计时与常用入口的数据读入各自的模块存储。打开旧配置时保留原文件，用户下次正常保存时写入新格式。遇到已有同标识独立包，随附版的旧数据单独保留。详见[旧布局与来源切换](adr/0010-sdk-module-migration.md)。

```text
App → LaunchBroker → DesktopHost
  ├─ StateStore → Workspace / Preferences
  ├─ IslandWindow → PanelSession / Display
  ├─ SettingsWindow → ModulePreferences / CardReviewWindow
  └─ ExtensionCatalog → NotchBase.SDK → 随附模块与独立包
```

- [App](../windows/NotchBase/App.cs) 用会话互斥锁维持单实例。第二次打开时，同账户的命名管道将设置请求或单个卡片路径交给原实例，导入仍需确认。
- [DesktopHost](../windows/NotchBase/DesktopHost.cs) 负责托盘、菜单和独立编辑窗口。[IslandWindow](../windows/NotchBase/Panel/IslandWindow.cs) 不激活前台窗口，使用物理屏幕位置判断指针，按目标屏幕的缩放换算布局。缩短页面时立即调整可见高度，[PanelSession](../windows/Core/PanelSession.cs) 单独延后收起判断。
- [窗口交互策略](../windows/Core/PanelSession.cs)按屏幕工作区和 DPI 定位顶边。收起时复用每 85 ms 一次的指针采样，展开后每 40 ms 检查移出。拖动、菜单和手动收起会中断停留。全屏时隐藏紧凑区并暂停顶边唤醒。
- [原生窗口](../windows/NotchBase/Platform/Desktop.cs)在开始收起时恢复穿透，展开前恢复交互。只有用户选择点击唤醒才会显示[顶边窗口](../windows/NotchBase/Panel/EdgeStrip.cs)。收起动效沿顶部中央裁剪当前画面，重开时从可见尺寸继续。托盘和[全局快捷键](../windows/NotchBase/Platform/PanelHotKey.cs)共用展开与收起入口。[交互和迁移决策](adr/0003-windows-edge-wake.md)说明旧配置如何沿用。
- [常驻岛](../windows/NotchBase/Panel/LiveCards.cs) 按模块标识保留至多两项选择。空列表沿用自动模式。渲染前过滤停用项，按实际内容启动采样或时钟刷新。共享时钟沿用卡片时区，其他共享和个人模块通过元数据提供入口。关闭鼠标穿透后，点击摘要定位到当前页中的对应卡片。
- [模块导入](../windows/NotchBase/Platform/DropFiles.cs) 位于设置里的模块列表。拖入时从原生 `CF_HDROP` 读取完整路径，再与文件选择器和启动参数共用文件校验。顶部面板在按住鼠标时让出系统贴靠操作。
- [CPU 与内存](../windows/NotchBase/SystemMonitor/Sampling.cs) 只在可见时读取。收起后释放卡片视图，暂停相应的采样和绘制。[计时](../windows/NotchBase/FocusTimer/Countdown.cs) 使用单调时间的截止值，暂停保留毫秒，隐藏时仅安排完成提醒，系统唤醒后复查。
- [StateStore](../windows/Core/StateStore.cs) 使用 `profile.lock` 串行提交设置，写入前核对加载时的文件摘要，通过同目录临时文件替换原记录。解析失败时保留 `settings.recovered.json`。[Workspace](../windows/Core/Workspace.cs) 迁移旧布局时只移除两项暂存模块标识，保留自定义分页。旧版列表与其临时文件留在原处。导入或删除失败时[恢复原卡片与顺序](../windows/Core/WorkspaceChanges.cs)。
- [ExtensionCatalog](../windows/NotchBase/Extensions/ExtensionCatalog.cs) 按启用状态管理原生模块和随应用编译的扩展。卡片可见时创建 WPF 视图，停用时释放上下文。视图自己的事件和后台工作由模块在卸载时解除。[快捷操作](../windows/NotchBase/Extensions/ModuleActions.cs)记录本次启用的上下文和操作标识，执行前重新解析。停用、移除或替换使旧菜单立即失效。
- [ModuleDrop](../windows/NotchBase/Platform/ModuleDrop.cs) 绑定到展开的卡片。悬停只核对格式。用户松手后读取数据，再检查当前接收者。文件优先，失败后结束本次投放。[独立预览](../windows/Tools/Preview.cs)复用同一处理。

以下各节说明 macOS 的具体实现。

## 从哪里读起

```text
main.swift → AppDelegate → AppEnvironment
  ├─ InitialLayout + AppSettings + LaunchAtLogin
  ├─ ModuleRegistry + PageLayout → BuiltInModules / ExtraModules / LocalCardCatalog / ModuleLibrary
  ├─ ModuleRuntime → ModuleHost → ModuleEditor
  ├─ NotchCoordinator
  │    ├─ PointerMonitor → DisplayCatalog / ScreenGeometry / PageSwipe
  │    ├─ PanelTransitionQueue → PanelWindowDriver → DynamicNotchKit
  │    ├─ PanelSession → CompactSlotView / NotchPanelView
  │    └─ FileDropController → FileTransfer → 接收模块
  └─ StatusItemController + SettingsWindowController
```

[AppDelegate](../Sources/NotchBase/App/AppDelegate.swift) 让已运行的实例处理重复启动，打开设置窗口。应用以 `LSUIElement` 和 `.accessory` 模式驻留菜单栏。[AppEnvironment](../Sources/NotchBase/App/AppEnvironment.swift) 负责初始化，设置、菜单和面板共用同一个注册表。

| 入口 | 职责 |
| --- | --- |
| [NotchBaseSDK](../SDK/Sources/NotchBaseSDK/ModuleAPI.swift) | 定义模块协议、宿主接口和[偏好存储](../SDK/Sources/NotchBaseSDK/SettingsStore.swift)。应用和个人扩展链接同一份 SDK。 |
| [ModuleRegistry](../Sources/NotchBase/Modules/ModuleRegistry.swift) | 按唯一、非空的模块 ID 管理安装、开关、顺序和可见性。清空所有模块后仍可打开设置。 |
| [ModuleRuntime](../Sources/NotchBase/Modules/ModuleRuntime.swift) | 为每个 `HostedModule` 绑定独立的 `ModuleHost`。打开菜单时记录操作 ID 和注册版本，点击时按当前启用状态重新查找操作。 |
| [NotchCoordinator](../Sources/NotchBase/Core/NotchCoordinator.swift) | 协调面板展示、换屏、预览、拖放和模块可见性。 |

## 模块注册与移除

启动时先由 [BuiltInModules](../Sources/NotchBase/BuiltIn/BuiltInModules.swift) 和 [ExtraModules](../Sources/NotchBase/Extras/ExtraModules.swift) 登记七张随附卡片，再加载个人版扩展和由 `--example-module` 指定的开发样例，最后恢复已导入的共享卡片和原生模块。

从 2.10.0 起，[ModuleIdentity](../Sources/NotchBase/Modules/ModuleIdentity.swift) 在读取布局时将六个旧标识映射到对应的 `dev.notchbase.*` 标识。仅转换原有随附模块的顺序、开关、移除项、分页、紧凑选择和静音。旧排序同时记录随附版和独立包时，两者分别保留原位置和偏好。模块仍使用各自原有的偏好键和恢复文件，外装模块的已批准记录单独验证。选择独立包时保留随附目录项，移除独立包后可恢复到原位置。

[InitialLayout](../Sources/NotchBase/App/InitialLayout.swift) 检查模块开关、排序、移除记录和分页偏好。已有任一键时沿用原布局，即使该键的值是空列表或 `false`。这些键都缺失时，通过常规偏好写入初始布局，开启七张卡片。

| 初始页码 | 卡片顺序 |
| --- | --- |
| 1 | CPU 与内存、文件中转、文字暂存 |
| 2 | 专注计时、常用入口、AI 额度 |
| 3 | 日历日程 |

[所有随附模块](SDK-PARITY.md)均使用公开 SDK。Mac 通过 `BuiltInModules` 和 `ExtraModules` 登记，Windows 通过 `ExtensionCatalog.Bundle` 登记。两端区分随附来源和已授权独立包，导入时都需要用户确认。详见[独立包的来源选择](adr/0007-bundled-native-packages.md)和[各服务的数据依据](AI-QUOTA-SOURCES.md)。

注册表读取每张卡片的开关，缺失时使用模块声明的 `isEnabledByDefault`。

- **随附模块**通过 `bundle` 登记 ID、标题和构造方法。停用保留设置入口。移除时，先由 `ShelfRestoring` 清理暂存副本，清理失败则保留模块。随后通知模块隐藏和停用，关闭编辑器，移除实例。目录保留 ID 与构造方法，重新添加时创建新实例并启用。
- **随个人版编译的 Swift 扩展**通过 `register` 接入。与已登记模块重名时返回 `false`，包括已移除的随附模块。安装或移除源码后重新编译个人版，详见[模块安装指南](INSTALL-MODULES.md)。
- **共享卡片**从文件导入。更新会替换实例，保留顺序、页码和开关。移除会清除卡片数据及这三项偏好，原文件可供再次导入。

模块移除后，运行时断开对应的宿主入口。安装列表变化时，旧菜单中的操作 ID 随注册版本一起失效。退出应用时，注册表让可见模块暂停工作，停用所有活动实例，保留用户选择。

可见性回调可以立即引发切页，例如模块从休眠中恢复时请求展示。Mac 注册表根据实际派发的状态继续处理最新请求，避免给其他页面的卡片送达旧通知。

## 原生模块的导入与恢复

两端的文件选择、双击和拖放共用预览入口。先按后缀分流，读取有大小上限的本机文件，按清单核对平台、标识、版本和载荷摘要。格式 2 在执行代码前核对最低版本和声明字段，用户确认后在加载时核对实际接口。预览只持有不可变快照。确认以本次预览和安装记录为准，安装包用整个文件的 SHA-256 命名。目录中的散落文件不会触发加载。

- **Mac**　[ModuleLibrary](../Sources/NotchBase/Modules/ModuleLibrary.swift) 在后台读取文件。[PluginStore](../Sources/NotchBase/Modules/PluginStore.swift) 用 `modules.nativePlugins.v1` 保存已同意的安装记录，文件收在应用支持目录的 `NotchBase/Plugins`。每次按需加载前核对副本和摘要，临时目录只写入这一份映像。[NativePluginLoader](../Sources/NotchBase/Modules/NativePluginLoader.swift) 验证 Mach-O 架构与签名，通过单一工厂取得 Swift 实例并核对标识与标题。加载中断留下标记时，下次启动先暂停该项。新旧实例交接时撤销原宿主连接，已载入的 Swift 映像保留到进程退出。
- **Windows**　[PluginFile](../windows/Core/PluginFile.cs) 和 [PluginMetadata](../windows/Core/PluginMetadata.cs) 读取清单与程序集元数据。[PluginStore](../windows/Core/PluginStore.cs) 管理副本及当前用户的 DPAPI 凭据。[PluginRuntime](../windows/NotchBase/Extensions/PluginRuntime.cs) 通过独立程序集上下文复用宿主的 SDK 类型。异常路径测试覆盖激活、视图、旧设置、失效上下文与回退。
- **状态交接**　首次安装可选页码。更新要求同一 ID、相同署名和更高版本，保留开关、顺序与页码。停用时更新保留一份上个版本，首次成功启用后再清除。安全模式阻止导入模块启动，支持移除。使用原生模块需要信任作者，共享宿主进程的具体含义见[开发指南](NATIVE-MODULES.md#运行与兼容性)。
- **恢复原版**　停用期间更新后，如果首次启用失败且备用副本不可用，用户可以重新导入上一份安装文件。预览按原记录核对标识、作者、版本和整包摘要，确认时复核停用状态与故障记录。恢复沿用原设置和布局，清空备用记录，等待用户手动启用。
- **诊断**　成功加载后记下模块版本，失败时记录阶段和恢复结果。历史版本没有诊断字段时照常恢复授权。复制文本按批准的字段组装，原始错误、路径和业务数据留在本机。
- **独立开发包**　[打包清单](../scripts/package_module_kit.py)只收录 SDK、开发命令、预览程序、公开示例、样本和文档。检查与打包读取声明，执行阶段另起预览进程并使用临时配置。安装到标准版后，模块数据和用户选择由原有存储接口接管。

## 共享卡片的导入流程

1. 访达打开、设置导入和拖入均由 [ModuleLibrary](../Sources/NotchBase/Modules/ModuleLibrary.swift) 处理。每次读取一个本机普通文件，扩展名为 `.notchmodule`。
2. 后台用 [SharedCard](../Sources/NotchBase/Modules/SharedCard.swift) 校验 UTF-8 JSON，文件上限 16 KiB，每张卡片允许 1–6 行。预览展示解析后的值。署名由文件作者填写，来源需由用户核实。
3. 确认时核对预览 ID、当前安装记录与卡片内容。同 ID 更新要求署名相同且版本号递增。应用保存用户确认的内容快照，后续可独立于来源文件加载。
4. [SharedCardModule](../Sources/NotchBase/Modules/SharedCardModule.swift) 将各行映射到宿主提供的时钟、复制文字或打开 HTTPS 链接。时钟按分钟刷新，复制和打开链接由点击触发，执行前检查实例状态。

## 面板与指针

[PanelPolicy](../Sources/NotchBase/Core/PanelPolicy.swift) 根据屏幕快照、偏好和手势样本选择目标。协调器处理休眠、唤醒、换屏和偏好变更。[ScreenGeometry](../Sources/NotchBase/Core/ScreenGeometry.swift) 将硬件刘海左右各扩 8 pt、上下各扩 3 pt 作为触发区，并裁到屏幕范围。无刘海屏幕使用顶部居中、宽 300 pt、高至少 20 pt 的触发区。

| 状态 | 进入 | 离开 |
| --- | --- | --- |
| `hidden` | 关闭完成后回收窗口，保留事件监听。 | 悬停、手动唤起、成功投放或模块请求展示。 |
| `compact` | 默认悬停显示，开启常驻后在启动和收起时显示。 | 点按展开。临时提示在指针移开 250 ms 后隐藏。 |
| `expanded` | 点按、直接悬停、菜单、预览或投放。 | 手动收起，或移开达到设定时长。固定、预览、菜单跟踪、拖放和临时展示期间暂停自动收起。 |

两种屏幕使用同一组紧凑槽位。点击时由 `CompactContent.resolve` 按当前选择和启用状态获取模块，`PageLayout.reveal` 切换页面，`PanelSession.revealRequest` 触发滚动。临时定位保留上次浏览页，手动翻页或收起面板时结束。无刘海时由 `NotchPanelView` 在同一悬浮窗口内切换紧凑提示和展开内容，黑色背景覆盖窗口库的内边距，透明阴影区域允许点击穿透。

`desiredMode` 记录最新请求，`mode` 记录稳定状态。`PanelTransitionQueue` 串行执行窗口操作，新请求可跳过过期的展示。重开前等待已开始的关闭完成，换屏时先回收旧窗口。收起动效结束后，窗口驱动结束残余淡入，解除旧内容视图和面板状态的关联。最后一个子菜单关闭后，协调器重新检查指针位置。

[PointerMonitor](../Sources/NotchBase/Core/PointerMonitor.swift) 观察本地和全局的移动、拖动与滚动事件。应用内点击负责展开和翻页，外部按下鼠标只用于结束收缩后的停留保护。手动关闭后，指针离开触发区才能再次悬停唤起。`PageSwipe` 每次横扫最多翻一页，过滤惯性滚动。纵向滚动交给内容区，文件拖出期间暂停翻页。

## 窗口、焦点与动画

[PanelWindowDriver](../Sources/NotchBase/Core/PanelWindowDriver.swift) 封装 DynamicNotchKit。布局变化后，宿主用 `contentView.fittingSize`、屏幕位置和 6 pt 容差更新命中范围。指针位于外部、文件正在拖出或窗口正在收起时，点击穿透至下层应用。

面板高度跟随当前页内容。收缩后指针落在新面板下方时，`PanelPointerReturn` 暂停自动收起，允许原地停留、微动和向上移回。主动远离或点击外部窗口会结束保护。分组卡片用 `CardPageRows` 按行高给末组留出空间，让翻页按钮位置稳定。

- **焦点**　宿主覆盖 `DynamicNotchPanel` 子类的 `canBecomeKey`，保留前台应用的键盘焦点。需要输入时使用独立编辑窗口。
- **换屏**　窗口库可能重建主屏窗口。驱动识别当前实例，在隐藏时回收多余窗口，在可见时恢复窗口层级、命中范围和投放代理。
- **关闭**　驱动暂存窗口控制器，解除它与库的关联后调用 `hide()`。旧视图继续播放收起动画，连续时钟到期后回收窗口。即使窗口被遮挡、AppKit 延迟透明度动画的完成回调，窗口也能按时回收。
- **动效**　[IslandMotion](../Sources/NotchBase/Core/IslandMotion.swift) 统一开合、翻页、按压和数据变化。默认展开 360 ms，形态转换和收起 300 ms，边缘淡出 50 ms。系统开启减弱动态效果后缩短开合，省略翻页位移、按压缩放、列表重排和采样动画。

## 布局与资源

[PageLayout](../Sources/NotchBase/Modules/PageLayout.swift) 按模块 ID 保存页码。[设置列表](../Sources/NotchBase/UI/LayoutSettings.swift) 在多页时调用 `modulesByPage(in:)` 分组，组内沿用注册表顺序。空页允许从其他页移入已启用模块。`moveWithinPage` 在当前页已启用项之间交换位置，保留其他模块的顺序。

`visibleModules(in:)` 为展开视图和生命周期提供同一份当前页列表。标准面板内容宽 380 pt，高度上限随屏幕变化，最高 420 pt。超高时内容区纵向滚动，标题和翻页点保持可见。物理刘海两侧按较宽的一侧保留对称空间，无刘海时按实际内容宽度居中。Mac 在布局回报卡片与滚动视区相交时开始刷新，收起时清空本轮可见集合。离开当前页与滚到屏幕外分别通知，例如同页滚动会保留文字暂存的撤销机会。Windows 以滚动窗口的实际范围决定是否采样和刷新时间。内容异步返回时，面板跟随新高度调整，保留滚动位置和控件状态。

Windows 通过 `IModulePresentation` 提供可见性事件、唤醒、紧凑文本和展开请求。两端都把界面刷新与截止任务分开，用户切页、收起或停用后会重新判断。手动指定的旧模块可以显示图标或名称，点击后仍按模块标识定位。

[模块数量与分页测试](RELEASING.md#性能基线)把进程资源、窗口过渡和卡片更新分开记录。仅在测试宿主中安装采样模块，每个场景使用隔离设置。

[PanelSession](../Sources/NotchBase/Core/PanelSession.swift) 分别记录预览和手动固定。预览会展开实际面板，触发可见性回调。点另一页可切换预览，再点当前页结束预览。原本固定的面板回到原页，其余情况通常收起。

模块通过 `reveal(for:)` 请求临时展示。请求时长须大于零，实际展示 1–10 秒。拖放期间或与固定页面冲突时，宿主拒绝请求。用户在菜单中主动选择卡片可以跨页。预览和临时定位都保留上次浏览页。

偏好、注册表和分页变化合并到下一轮更新。`ModuleRegistry.present` 只通知可见性发生变化的模块。[CPU 与内存](../Sources/NotchBase/SystemMonitor/SystemMonitorModule.swift) 在后台采样，主执行器发布快照，隐藏或停用时停止采样并丢弃迟到的读数。

## 编辑窗口与系统服务

[模块卡片](../Sources/NotchBase/UI/ModuleCardView.swift)与菜单共用运行时。用户执行操作时，模块可在同步回调中请求[编辑窗口](../Sources/NotchBase/App/ModuleEditor.swift)。宿主核对启用状态和操作发起者，同一时间保留一个编辑器。已有编辑器时请求返回 `false`，同一模块再次请求还会将原窗口置前。面板收起后仍保留草稿。`ModuleWithTemporaryWork` 为关窗、停用和退出提供提示。

| 模块 | 实现 |
| --- | --- |
| [常用入口](../Sources/NotchBase/QuickAccess/QuickAccessModule.swift) | 普通点击沿用系统打开方式。从行末菜单打开终端时，先检查本机目录和应用，再通过 `NSWorkspace` 向 iTerm2 或 macOS 终端传入文件夹或普通文件的父目录 URL。终端管理 shell、主题和会话。 |
| [文字暂存](../Sources/NotchBase/TextShelf/TextShelfModule.swift) | 点按条目时复制。独立编辑器在内存中保留草稿，提交后才写入列表。 |
| [专注计时](../Sources/NotchBase/FocusTimer/FocusTimerModule.swift) | 用单调时钟计算剩余时间。隐藏时暂停界面刷新，保留到期提醒任务。停用时取消任务。 |
| [日历日程](../Sources/NotchBase/Calendar/CalendarModule.swift) | 本地计算月历。用户连接后按需请求完整日历访问权限。EventKit 的查询和写入集中在 `SystemCalendarSource` 这个 actor。 |

### 日历缓存与编辑

`EventMonthSnapshot` 按自然月读取事件，以本地日期为索引。跨日事件在各天引用同一条月内记录，结束于零点的事件计到前一天。同月切日复用缓存或正在进行的查询，返回后展示最后选中的日期。切到其他月时取消旧请求。

缓存按最近访问顺序保留最多 12 个月、合计 4096 条事件。超限时先淘汰最久未访问的月份。单月超过 4096 条时直接用于本次显示。卡片隐藏后清空当前列表并暂停查询，连续隐藏 15 分钟后释放缓存。断开连接、检测到授权撤销、系统日历变更、切换时区或标题显示设置、主动刷新、保存或删除日程都会使缓存失效。

[日程编辑器](../Sources/NotchBase/Calendar/CalendarEditor.swift) 在内存中编辑标题、起止时间和全天状态。新建使用系统默认的可写日历。保存或确认删除前复核访问权限、目标日历和原日程快照。只读、重复和邀请日程交给系统「日历」管理。隐藏标题仅影响卡片列表，打开详情仍可查看标题。

## 偏好和升级

标准版与个人版使用同一个应用标识 `dev.notchbase.app`，共享本机偏好和暂存列表。登录项由 `SMAppService.mainApp` 管理，激活应用或打开设置时刷新。窗口位置由 AppKit 保存。

| UserDefaults 键 | 存储规则 |
| --- | --- |
| `settings.display` | 缺失或无效时自动选屏，`pointer` 表示跟随鼠标，UUID 表示固定屏幕。临时断开保留选择。 |
| `settings.alwaysShowCompact` | 默认关闭。开启后普通收起回到紧凑提示，休眠和退出时释放窗口。 |
| `settings.hoverMode`、`settings.showStatusItem` | 默认显示紧凑提示和菜单栏图标。关闭悬停后保留菜单入口。 |
| `settings.hoverDelay`、`settings.hideDelay` | 单位为毫秒，默认分别为 0 和 500。 |
| `settings.leading`、`settings.trailing` | 缺失为自动，空串为默认提示，其他值为模块 ID。 |
| `modules.enabledOverrides`、`modules.order` | 显式开关与用户排序。新模块排在已排序模块之后。 |
| `modules.sharedCards.v1` | 按共享 ID 存储确认的卡片内容，启动时重新校验，最多 24 张。 |
| `modules.removed` | 已移除的随附模块 ID。启动时跳过实例创建。 |
| `modules.options.<模块 ID>` | 模块的 Codable 配置。保存默认值时清除此键。 |
| `modules.data.quick-access.entries` | 常用入口的路径与标识，独立于显示偏好。 |
| `pages.count`、`pages.assignments` | 1–6 页，内部索引从 0 开始。缩减页数时将被移除页面的模块并入末页。 |
| `pages.remember`、`pages.last` | 默认从首页开始，启用记忆后恢复上次浏览页。 |

常用入口优先使用自己的终端偏好，其次读取旧项目终端的外部应用选择。缺少有效记录时优先使用已安装的 iTerm2，否则使用 macOS 终端。

### 暂存列表

文件中转和文字暂存各自管理 `restoreOnLaunch`，默认开启。旧配置缺少该字段时沿用默认值，已保存的 `false` 继续生效。1.9.2 在所有选项都等于当时的默认值时会移除整个配置键，这类配置升级后会开启恢复。

[ShelfSnapshot](../SDK/Sources/NotchBaseSDK/ShelfSnapshot.swift) 在列表更新时原子写入二进制 plist。目录为 `~/Library/Application Support/NotchBase/Shelves/`，新建目录权限为 `0700`，文件权限为 `0600`。每个文件上限 8 MiB，内容未加密。

- `files.plist` 保存按顺序排列的本机绝对路径。恢复时校验格式、去重，保留暂时离线的路径。拖出或在访达中显示时检查原件。
- `text.plist` 保存已加入列表的文字原文。编辑器中的草稿只保留在内存中。

恢复失败时暂停写回。下一次投放或保存草稿会先重试读取，成功后再合并新内容。若读取仍然失败，模块返回失败提示，保留磁盘上的旧副本和当前编辑草稿。

| 操作 | 暂存数据 |
| --- | --- |
| 停用模块 | 保留已保存的列表。 |
| 关闭恢复 | 删除对应副本，当前列表仍可用。 |
| 重新开启恢复或恢复默认设置 | 保存当前列表，后续更新继续写入。 |
| 清空列表或移除模块 | 删除对应副本，保留原文件和恢复偏好。重新添加模块时列表为空。 |

## 投放与拖出

1. [FileTransfer](../Sources/NotchBase/Core/FileTransfer.swift) 按类型匹配已启用的接收模块，优先当前页，再按用户顺序选择。文件优先于文字。纯文本限单条，须包含非空白字符，UTF-8 上限 64 KiB。
2. 隐藏或紧凑时，拖动靠近唤起区会准备非激活窗口。展开时复用已有窗口。面板和临时接收区分别高于状态栏一层和两层，位于系统拖动图像下方。AppKit 确认允许复制且命中接收区后显示提示。
3. [FileDropController](../Sources/NotchBase/Core/FileDropController.swift) 记录会话编号、类型和接收对象。准备成功后按当前拖动信息交付，接收者或类型变化时取消交付。同一序号最多交付一次。拖动期间检查遗失的结束事件。
4. [文件中转](../Sources/NotchBase/FileShelf/FileShelfModule.swift) 按本机路径去重。原生拖出使用复制操作，期间暂停接收自身投放。取消时保留条目，复制成功后可按偏好移除条目。

## 构建边界

[构建脚本](../scripts/build_app.sh) 固定使用 DynamicNotchKit 1.1.0。完整 Xcode 优先走 SwiftPM。命令行兼容构建从固定提交导出依赖副本，用 `EnvironmentKey` 替换 `@Entry`，移除 `#Preview` 并适配 `onChange`。两条路径均校验依赖提交。

标准版编译 `Sources/NotchBase/` 和 `SDK/Sources/NotchBaseSDK/`。个人版 `--local` 额外收集 `LocalModules/Sources/` 和 `LocalModules/Cards/`，生成临时的 `LocalCardCatalog`，启用 `NOTCHBASE_LOCAL` 并写入 `NotchBaseLocalBuild` 标记。产物存放在 `build/local/`。Swift 扩展和宿主共享进程及访问权限，请先审阅源码。

标准构建输入摘要用于检查构建是否过期，发布 ZIP 的 SHA-256 用于校验下载文件。详见[测试与发布](RELEASING.md)。

## 诊断

```bash
open build/NotchBase.app --args --verbose --show-panel
log show --last 2m --predicate 'subsystem == "dev.notchbase.app"' --style compact
```

启动前先退出旧进程。`--settings` 打开设置，`--show-panel=compact` 固定紧凑态，`--show-panel` 固定展开态。用 `--verbose` 或 `NOTCHBASE_LOG=1` 开启诊断日志。排查窗口关闭时，对照 `request hidden`、`settled hidden` 和采样停止的日志。
