# 架构与决策

[返回首页](../README.md) · [编写模块](MODULES.md) · [测试与发布](RELEASING.md) · [路线图](ROADMAP.md)

NotchBase 把窗口、手势、配置和资源生命周期集中在底座里。功能模块只关心自己的数据和视图。默认不常驻刘海窗口，面板隐藏时通知模块暂停持续任务。

## 代码怎么读

```text
main.swift → AppDelegate → AppEnvironment
                             ├─ AppSettings / LaunchAtLogin
                             ├─ ModuleRegistry / PageLayout
                             ├─ NotchCoordinator → DynamicNotchKit
                             │                    ├─ CompactSlotView
                             │                    └─ NotchPanelView → ModuleCardView
                             ├─ StatusItemController
                             └─ SettingsWindowController → SettingsView
```

- `App/` 负责应用生命周期和设置窗口。`AppEnvironment.registerModules(in:)` 依次注册基础模块、个人构建的扩展和显式请求的开发样例。设置窗口、菜单栏和面板共用一份偏好与模块实例。
- `Core/` 负责屏幕选择、指针事件、面板状态机和窗口适配，业务模块无需引用窗口库。
- `Modules/` 定义 `NotchModule`、`ModuleRegistry`、`PageLayout`，提供一个显式启用的开发样例。
- [`BuiltIn/`](../Sources/NotchBase/BuiltIn/BuiltInModules.swift) 注册两张默认启用的基础卡片。CPU 与内存按可见性启停采样，文件中转在内存里维护本次会话的引用。两者都通过模块协议接入，底座可以在两张卡片都关闭时继续工作。
- `UI/` 提供卡片外壳、紧凑指示、空页、标题栏和设置控件。`Core/PanelSession.swift` 保存固定、拖动、投放定位和高度上限，不写入偏好。
- `Tests/` 使用可执行检查程序。`./scripts/test.sh` 直接调用 Swift 编译器，使用隔离偏好域和独立的测试模块。

`Info.plist` 中的 `LSUIElement` 与入口处的 `.accessory` 保持菜单栏应用形态。Finder 再次打开应用会唤起设置。并存的开发版和安装版通过相同 Bundle ID 检测已运行实例，后启动的实例通知已有实例打开设置后退出。检验另一份构建前先退出已有实例。

## 面板与指针

`NotchCoordinator` 区分目标状态 `desiredMode` 和动画结束后的状态 `mode`。窗口操作串行执行。新动作打断展开和形态切换之后的固定等待，跳过被取代的请求。已经开始的窗口关闭需要完整收尾，期间重新进入刘海的请求会保留。

| 状态 | 进入 | 离开 |
| --- | --- | --- |
| `hidden` | 无面板窗口。保留唤起用的事件监听。 | 指针停留达到偏好时长或用户手动展开。 |
| `compact` | 默认悬停时出现两侧指示。 | 点击展开，移开 250 ms 后收起。 |
| `expanded` | 点击、直接悬停、菜单、设置预览。 | 点收起按钮或硬件刘海，或移开达到设置时长。固定时不会自动收起。 |

`ScreenGeometry` 优先选择带刘海的屏幕，将硬件矩形左右扩 8 pt、上下扩 3 pt 得到触发区。无刘海时取主屏菜单栏中间 300 pt，紧凑请求转换成展开。指针提前离开会取消等待。手动收起后，指针离开触发区前不会再自动打开。菜单手动展开会等指针进入过面板才开始判断移出。

`PointerMonitor` 将本地和全局移动、拖拽、滚动事件传给协调器。点击只监听本应用，未注册键盘事件。面板不获取焦点，滚动可能派发给其他应用，翻页按指针是否落在面板内判断。累计横向位移超过阈值才翻页，一次手势最多翻一页，忽略该手势剩余的惯性滚动。垂直滚动交给内容区。

DynamicNotchKit 的透明窗口占屏幕半宽、半高。协调器按 `contentView.fittingSize` 和屏幕位置计算可交互区域，另加 6 pt 容差。指针在外面或开始收起时打开 `ignoresMouseEvents`。切页、内容更新或重排触发 `onGeometryChange`，在下一轮布局后重新计算。显示器参数改变时取消悬停，收起正在显示的面板，并清理库在隐藏时重建的窗口。

## 布局与资源

`PageLayout.visibleModules(in:)` 让界面和生命周期使用同一份当前页列表。仅渲染这一页，卡片宽度由 380 pt 的面板统一约束。`ViewThatFits` 优先使用自然高度，超出窗口预算才换成纵向滚动，卡片区域上限为 420 pt。标题和翻页点一直可见。系统启用减弱动态效果时，缩短面板动画并取消翻页过渡。

紧凑态用 `CompactContent.resolve` 在两侧分别解析模块和视图。自动模式按排序选择，明确指定的模块优先。两侧等宽是为了避免库按两侧宽度差平移整个刘海。设置里的缩略预览可用静态占位，不单独启动服务。

`ModuleRegistry.present` 对前后可见 ID 集合做差，只通知发生变化的模块。`NotchCoordinator` 合并同一轮偏好、注册表和分页通知，等 `@Published` 完成赋值后重新解析。停用可见模块时先通知不可见，再停用。模块的异步工作需要自行取消和释放。隐藏时，底座仍可响应菜单、指针与屏幕变化。

## 偏好和升级

保留 `dev.notchbase.app` 作为本机应用标识。以下数据由 `UserDefaults` 保存，应用升级无需重置偏好。

| 键 | 含义与缺省行为 |
| --- | --- |
| `settings.hoverMode`、`settings.showStatusItem` | 默认紧凑提示、显示图标。关闭悬停时保留菜单入口。 |
| `settings.hoverDelay`、`settings.hideDelay` | 单位为毫秒，无效值分别回退到 0 和 500。 |
| `settings.leading`、`settings.trailing` | 缺失为自动，空串为默认提示，其他值为模块 ID。 |
| `modules.enabledOverrides`、`modules.order` | 显式开关与用户排序。新模块排在已排序模块之后。 |
| `modules.options.<模块 ID>` | 独立模块的 Codable 配置。重置时仅移除此键。业务数据由模块自行管理。 |
| `pages.count`、`pages.assignments` | 1–6 页，内部索引从 0 开始。缩减页数会把被移除页面的模块并入末页。 |
| `pages.remember`、`pages.last` | 默认每次从首页开始。用户启用记忆后恢复上次浏览页。 |

登录项状态由 `SMAppService.mainApp` 管理，应用激活或进入设置时重新读取。窗口位置单独通过 AppKit 自动保存。`--example-module` 才注册开发样例，保留它已有的开关与分配记录。

## 系统接口和失败处理

### 文件拖放

`FileTransfer` 负责文件 URL 过滤、去重和模块选择。`FileDropReceiving` 是可选能力，与是否提供设置或紧凑态指示无关。当前页优先，再按模块顺序选择目标。没有已启用的接收模块时不显示投放区。

- `IslandWindowLevel` 将岛与临时接收区分别放到状态栏上方一层和两层。每次创建窗口都要重设。库默认使用屏保层，在当前 macOS 上会盖住拖动图像。测试通过 `CGWindowLevelForKey(.draggingWindow)` 读取系统实际层级，验证窗口在菜单栏和拖动图像之间。
- 隐藏或紧凑时，`PointerMonitor` 在拖动靠近时通知底座预备非激活窗口。展开时复用已有的岛窗口，只在其可见范围内接受文件。`FileDropController` 给两种窗口注册原生文件 URL 类型，`PanelFileDrop` 只呈现提示。预备窗口本身不会显示「松开」。
- `draggingEntered` 和 `draggingUpdated` 依据当前 `NSDraggingInfo` 的类型与复制权限显示提示。`prepareForDragOperation` 确认接收，`performDragOperation` 从本次拖放的粘贴板读取本机 URL，同步交给仍然启用的原接收者，成功后定位卡片。标准拖动粘贴板只作提早唤醒的线索，详见 [Apple 的拖放目标说明](https://developer.apple.com/library/archive/documentation/Cocoa/Conceptual/DragandDrop/Concepts/dragdestination.html)。
- 旧版每 120 ms 检查一次按键，松手到投递之间可能提前撤销接收。现在用系统的退出和结束回调管理会话，定时检查只在拖动期间兜底。回归测试在确认后延迟 210 ms 并移开位置，要求仍交付一次。重复回调、注销模块、拖出边界后取消均不得增加条目。
- `FileDragHandle` 通过原生拖动会话向外部应用提供可复制的文件引用。横向翻页跳过文件行。拖出时暂停自动收起，同时让底座的透明窗口穿透，完成后按指针位置恢复。
- 标准版的文件接收者是 `FileShelfModule`。文件中转负责去重后的列表、清空与拖出成功后的移除规则，窗口和投放路由只依赖模块协议。停用它且没有其他接收者时，投放区不再出现。

## 构建边界

标准构建只从 `Sources/NotchBase` 收集应用源码。SwiftPM 和命令行构建均排除 `LocalModules/`。本地源码放在仓库根目录下独立的 `LocalModules/Sources/`，通过显式的 `--local` 构建参数编译。编译条件 `NOTCHBASE_LOCAL` 控制注册入口，产物位于 `build/local/`，并附加 `NotchBaseLocalBuild` 标记。

标准版与个人版使用同一个应用标识和本机偏好域，同时只运行一个实例。打包脚本只读取标准路径，还会核对应用的 Info.plist 是否与受版本管理的文件一致，避免将带本机标记的应用打成发布包。

## 窗口库兼容层

`Package.swift` 固定 DynamicNotchKit 1.1.0。`NotchPanelFocus` 集中处理平台适配，升级库时重点复查以下行为。

1. 库的面板可成为键盘焦点窗口。曾观察到首次聚焦激活文本服务、主线程停顿。适配层只对该类调整 `canBecomeKey`，保留鼠标点击。涉及文字编辑的模块需另外设计焦点策略。
2. 库通常在收起约 0.25 秒后开始 0.15 秒的淡出，再销毁窗口。`PanelAnimatorProxy` 拦截这次透明度写入，保留等长占位动画，给形状收缩留足时间。将 `fadesOutOnHide` 设为 `true` 可恢复库的淡出。
3. `IslandMotion` 统一管理开合、切换、页面、按压、内容和数据过渡。默认展开 360 ms、紧凑与展开切换 300 ms、收起 300 ms。末尾 50 ms 淡出肩部与阴影。开启减弱动态效果后缩短开合，取消位移翻页、按压缩放、列表重排和采样动画。运行期间跟随系统变化。
4. 升级库时对照查看居中、收起末帧、透明区域的点击穿透、屏幕变化、减弱动态效果和文本焦点。旧版动画测量不代表当前版已逐帧复测。

## 构建与诊断

`scripts/build_app.sh` 优先使用完整 Xcode 的 SwiftPM。只有 Command Line Tools 或 SwiftPM 构建失败时，通过 `swiftc` 编译固定版本依赖。兼容路径在临时副本中用 `EnvironmentKey` 替换 `@Entry`、移除 `#Preview`。签名和校验通过后再发布应用与 ZIP，失败时保留先前的应用包。图标生成入口为 `scripts/generate_icon.swift`。对外下载包由 `scripts/package_release.sh` 另行生成，包含应用、许可与署名文件，校验值单独发布。

```bash
./scripts/test.sh
./scripts/test_file_drop.sh
./scripts/build_app.sh
./scripts/test_panel.sh
codesign --verify --deep --strict --verbose=2 build/NotchBase.app
open build/NotchBase.app --args --verbose --show-panel
log show --last 2m --predicate 'subsystem == "dev.notchbase.app"' --style compact
defaults read dev.notchbase.app
```

`test_panel.sh` 需要已登录的 macOS 图形会话和已构建的窗口库。它会短暂显示独立的测试面板，直接调用原生投放代理并检查视图命中、穿透、连续开合和翻页高度。真实跨应用投放使用「文件中转」在访达用鼠标验证。

启动参数只作用于新进程。`--settings` 打开设置，`--show-panel=compact` 固定紧凑态，`--show-panel` 固定展开态。诊断日志默认关闭，`--verbose` 或 `NOTCHBASE_LOG=1` 可打开。重点检查 `request hidden` 到 `settled hidden` 之间的时序、窗口销毁标记和模块停止日志。
