# 架构与决策

[首页](../README.md) · [编写模块](MODULES.md) · [显示器](DISPLAYS.md) · [测试与发布](RELEASING.md)

一份应用环境、一组模块实例、一个可见的面板。窗口可以随时回收，跨页、跨屏的数据由模块持有。面板外壳管理动效和命中区域，卡片只声明自己需要的能力。

## 从哪里读起

```text
main.swift → AppDelegate → AppEnvironment
  ├─ AppSettings + LaunchAtLogin
  ├─ ModuleRegistry + PageLayout → BuiltInModules / ExtraModules / 个人注册入口
  ├─ ModuleRuntime → ModuleHost → ModuleEditor
  ├─ NotchCoordinator
  │    ├─ PointerMonitor → DisplayCatalog / ScreenGeometry / PageSwipe
  │    ├─ PanelTransitionQueue → PanelWindowDriver → DynamicNotchKit
  │    ├─ PanelSession → CompactSlotView / NotchPanelView
  │    └─ FileDropController → FileTransfer → 接收模块
  └─ StatusItemController + SettingsWindowController
```

- [应用入口](../Sources/NotchBase/App/AppEnvironment.swift)先登记基础模块和[可选模块](../Sources/NotchBase/Extras/ExtraModules.swift)，再注册个人构建的扩展和显式请求的开发样例。菜单栏、设置和面板共享实例。`LSUIElement` 与 `.accessory` 让应用驻留菜单栏。重复启动时由现有实例打开设置。
- [SDK](../SDK/Sources/NotchBaseSDK/ModuleAPI.swift)只包含公开协议、类型和[偏好存储](../SDK/Sources/NotchBaseSDK/SettingsStore.swift)。宿主和个人扩展链接同一份协议。应用内保留旧类型名，原模块可以沿用原有注册方式。
- [注册表](../Sources/NotchBase/Modules/ModuleRegistry.swift)只接受唯一且非空的标识。它管理开关、顺序和可见性。布局、模块接口及业务数据互相独立。两个基础模块都停用时仍可进入设置。
- [运行时](../Sources/NotchBase/Modules/ModuleRuntime.swift)为每张卡片提供绑定自身标识的宿主入口。打开菜单时生成操作快照，点击时重新解析模块和操作。停用时关闭所属编辑窗口，退出时停止任务并保留开关。

## 随附模块的开关与移除

`bundle` 登记随附模块的标识、标题与构造方法。已停用的卡片仍有设置入口。移除时先撤销可见性、停用并关闭编辑器，再从列表移除实例。下次启动跳过构造，保留目录中的恢复入口。重新添加会创建新实例并启用，继续读取保存的偏好。旧的宿主对象和菜单动作失效，避免把旧事件交给同名新实例。

个人模块通过 `register` 接入，可沿用原有开关。随附模块即使已移除也会保留其 ID，重名注册返回 `false`。共享源码的安装和移除需重新编译，见[共享模块安装指南](INSTALL-MODULES.md)。

## 可直接导入的共享卡片

[SharedCard](../Sources/NotchBase/Modules/SharedCard.swift) 只解析有大小和字段限制的 UTF-8 数据。系统只关联专用扩展名。访达打开、设置导入及拖入共用[同一个流程](../Sources/NotchBase/Modules/SharedCardLibrary.swift)。后台读取普通本机文件后，预览持有值快照。确认时重新核对请求与现有版本，不重读文件，不保存来源路径。

[共享卡片视图](../Sources/NotchBase/Modules/SharedCardModule.swift)按行使用宿主预置的时钟、纯文本复制或 HTTPS 入口。只在显示时钟时使用分钟时间线，点击动作会检查实例是否仍处于活动状态。卡片不提供脚本、回调或外部二进制代码。署名来自文件，不能证明作者身份。

同 ID 更新须保持署名且提高版本号。替换旧实例时保留顺序、位置和启用状态。移除会清除本地卡片数据、排序、开关和分页分配，不修改来源文件。要再次安装需重新导入。

## 面板与指针

面板中的次要操作使用原生菜单。跟踪菜单和子菜单期间暂停自动收起，最后一个菜单关闭时重新按指针位置判断。菜单栏与右键菜单打开时按当前启用的模块生成操作。

[选屏和状态策略](../Sources/NotchBase/Core/PanelPolicy.swift)只读屏幕快照、偏好和手势样本。指针命中另一块屏幕的触发区时才在屏间迁移。休眠、唤醒、显示器变化和切换偏好由[协调器](../Sources/NotchBase/Core/NotchCoordinator.swift)处理。硬件刘海的触发区左右扩 8 pt、上下扩 3 pt。无刘海时使用顶部中央 300 pt，至少保留 20 pt 高度。

| 状态 | 如何进入 | 如何离开 |
| --- | --- | --- |
| `hidden` | 完成关闭后释放窗口，保留事件监听。 | 指针停留、手动唤起、投放成功或短暂展示。 |
| `compact` | 带刘海的屏幕默认显示两侧指示。 | 点击展开，或移开 250 ms 后收起。 |
| `expanded` | 点击、直接悬停、菜单、预览、投放。无刘海时紧凑请求直接展开。 | 手动收起或移开达到设定时长。固定、拖动或短暂展示期间暂停自动收起。 |

`desiredMode` 表示最新请求，`mode` 表示已经稳定的状态。新请求可以跳过过期的展开等待。已经开始的关闭会先结束，再处理重开。强制换屏时，即使新旧形态相同也要先回收旧窗口。退出时禁止再次提交展示请求。

`PointerMonitor` 观察移动、拖动和滚动，点击只在本应用处理。横向位移超过阈值后每次手势最多翻一页，忽略其余惯性滚动。垂直滚动交给内容区，拖动文件行不会触发翻页。手动关闭后要离开触发区才能再次自动唤起。

## 窗口、焦点与动画

[窗口驱动](../Sources/NotchBase/Core/PanelWindowDriver.swift)封装 DynamicNotchKit 1.1.0。实际交互范围由 `contentView.fittingSize`、屏幕位置和 6 pt 容差计算。尺寸变化后在下一轮布局刷新。指针在外部、拖出或正在收起时让透明窗口穿透。

1. 仅对窗口库的 `DynamicNotchPanel` 子类覆盖 `canBecomeKey`。普通卡片不获取键盘焦点。需要文字输入时，由用户点击快捷操作或卡片内绑定的操作，再在这次同步调用内请求独立的 `ModuleEditor`。同时只允许一个编辑器，同一模块再次请求会保留原草稿。
2. 窗口库会在屏幕变化时重建主屏窗口。驱动只观察当前实例，清理隐藏时的多余窗口。可见时恢复窗口层级、命中范围和投放代理，避免新窗口遮住系统拖动图像。
3. 开始关闭时由驱动暂存旧窗口控制器，并让旧视图继续观察形状动画。解除与库的窗口关联后调用 `hide()`，用连续时钟按动画期限回收，避免等待被遮挡窗口的透明度回调。退出时同时回收正在关闭的窗口。
4. [IslandMotion](../Sources/NotchBase/Core/IslandMotion.swift)统一开合、翻页、按压和数据变化。默认展开 360 ms、形态转换和收起 300 ms，最后 50 ms 淡出边缘。开启减弱动态效果时缩短开合，取消位移翻页、按压缩放、列表重排和采样动画。

## 可选模块与编辑窗口

[模块卡片](../Sources/NotchBase/UI/ModuleCardView.swift)将自身的标识绑定到操作入口。设置与菜单使用相同的运行时。呈现编辑器之前重新检查启用状态、操作标识和当前请求者。独立 SDK 的协议保持兼容。应用内部的 `ModuleWithTemporaryWork` 提供停用和退出前的提示文案。

[独立编辑窗口](../Sources/NotchBase/App/ModuleEditor.swift)按请求模块选择表单或工作区。实现内部 `WorkspaceModule` 的模块提供最小尺寸、初始尺寸、窗口按键和关闭回调。标题栏下方延伸的区域由工作区布局，系统窗口按钮保留在原位。普通编辑器沿用表单边距与退出键行为。工作区可按需声明 `workspaceDropsFromTop`，宿主只在新建时计算显示器、安全区域、Dock 和图钉占用，按最终尺寸布局。短动效只改变透明度和内容层位移，减弱动态效果时取消位移。应用失活后释放下拉窗口。公开 SDK 保持原有接口。

[终端工作区](../Sources/NotchBase/Extras/TerminalWorkspace.swift)使用固定高度的状态栏。搜索、导航和路径操作在同一行切换，避免重排终端。OSC 7 目录只供显示和用户发起的路径识别，不参与进程启动或偏好写入。[分屏](../Sources/NotchBase/Extras/TerminalPanes.swift)只保存两个会话标识、排列方向、比例和临时放大状态。稳定的会话标识决定视图挂载，焦点变化保留两个窗格的位置。主窗口只把快捷键转交当前工作区。[旧版配置档案](../Sources/NotchBase/Extras/TerminalProfiles.swift)先校验启动目录，再一次更新终端的独立偏好。已有会话不接收切换目录的命令。

[命令活动](../Sources/NotchBase/Extras/TerminalActivity.swift)由本地 zsh 的 preexec 与 precmd 钩子报告。私有启动目录权限为 0700，文件为 0600。每个会话独立匹配 OSC 6973 的随机通道、事件顺序和短载荷。标记驱动状态显示、导航和提醒，执行期间暂停接收文件。时间来自单调时钟，状态在命令边界更新。后台标签只在首次出现未读输出时设置标记。没有轮询或常驻计时器，命令标记不写入偏好。

[命令标记](../Sources/NotchBase/Extras/TerminalMarks.swift)借助 OSC 133 区分提示符、输入和输出。在命令开始时弱引用提示符行，记录位置、时间与目录，结束时补上状态。每个会话最多保留 128 个标记。正常滚动使用累计淘汰行数校准位置，遇到重排再按行对象查找。缓冲行被复用后丢弃无效位置。[导航](../Sources/NotchBase/Extras/TerminalNavigation.swift)合并高亮刷新。滚动时根据编号校验目标与相邻边界。无效时才重新整理标记。滚动条更新合并到下一轮主线程，PTY 字节仍按原顺序交给 SwiftTerm。输出查找复用上游的行缓存，超过 512 行时跳过全量统计。

[终端视图](../Sources/NotchBase/Extras/TerminalSurface.swift)把宽字符列和软换行还原成逻辑行。用户明确请求时才在后台[识别路径](../Sources/NotchBase/Extras/TerminalPaths.swift)，每次最多尝试四个候选。切换标签、发起新检查或开始输入时取消旧结果。[文件拖入](../Sources/NotchBase/Extras/TerminalDrop.swift)按窗格接收本地文件 URL，悬停期间仅检查类型与几何位置。松手时固定落点并复查窗口、序号、拖放板和提示符状态。通过后沿用终端的括号粘贴模式发送逐项引用的绝对路径，不合成回车。与刘海的文件中转分别接收，不改变底座或 SDK。

[命令块](../Sources/NotchBase/Extras/TerminalBlocks.swift)按提示符、输入、输出角色和开始结束行恢复可见文本。[快速命令](../Sources/NotchBase/Extras/TerminalCommands.swift)打开时取当前会话的输入快照，不解析输出。匹配、简写和去重在临时列表内完成。普通历史不持久化，主动收藏最多 12 条。历史筛选用提示符报告的目录，不能用它启动进程。

[面板](../Sources/NotchBase/Extras/TerminalReader.swift)复用终端的查找输入控件。展开才读取对应输出，布局上限为 8,192 个字符。复制前复核内容，回填前复核命令和空提示符。面板与工作区管理期间撤销底层视图的拖放注册，终端保持原尺寸并继续接收数据。关闭时恢复键盘焦点。

[编辑器](../Sources/NotchBase/Extras/TerminalEditor.swift)把文件位置转换为指定应用的打开请求，目标解析与实际启动分离。执行前复查本地文件类型和可读性。通过 NSWorkspace 指定应用，或向 xed 传独立参数。目录显示、文件检查和外部启动分别由不同的用户操作触发。

[项目布局](../Sources/NotchBase/Extras/TerminalProjects.swift)只在显式保存时从受管 zsh 进程查询工作目录。偏好只记标签序号与布局，不持有进程或运行时 UUID。[工作区视图](../Sources/NotchBase/Extras/TerminalProjectBrowser.swift)对更新、删除和切换固定原有目标。恢复时校验索引与目录，独立准备新标签，确认各自提示符及真实目录后才以新标识重建配对。失败、超时或关窗撤销时清理未接管的进程。冷启动必须先经宿主同步授权。

[终端会话](../Sources/NotchBase/Extras/TerminalSession.swift)持有 SwiftTerm 视图和子进程。视图离开窗口时仍可处理输出，挂回时继续使用原有的 PTY。新建会话才启动 shell。关窗、停用和结束标签各有不同的生命周期。用户粘贴时才读取通用剪贴板，终端转义序列无法借此访问剪贴板。

[可选模块设计](EXTRAS.md)列出各自的数据寿命。电池仅在可见时监听变化。日历和音乐需要显式连接，隐藏后停止刷新并清除详情。计时使用单调时钟，隐藏后只在到期时唤醒。停用会结束会话并取消任务。

## 模块、布局与资源

`PageLayout.visibleModules(in:)` 让界面和生命周期使用同一份列表。只渲染当前页。卡片由 380 pt 宽的面板约束，内容区高度上限随屏幕变化，最高 420 pt。超高时使用纵向滚动，标题和翻页点仍可见。紧凑态以等宽槽位保持居中。预览不单独启动服务。

`ModuleRegistry.present` 只通知前后可见集合发生变化的模块。偏好、注册表和分页变化合并到下一轮更新。停用时先通知不可见，再通知停用。CPU 与内存使用后台任务采样并在主执行器上发布一份快照，取消后拒绝迟到的读数。隐藏、停用和结束时暂停工作。

模块请求临时展示的时长限定为 1–10 秒。它不能抢占拖放或用户固定的其他页面。用户从菜单明确选择某张卡片时允许跨页。临时定位不覆盖记住的浏览页，结束后根据指针和图钉决定是否收起。

## 偏好和升级

保留 `dev.notchbase.app` 作为应用标识，标准版和个人版共享本机偏好。在「已启用」调整顺序会跳过停用项，同时保留当前构建没有注册的模块位置。

| 键 | 含义与缺省行为 |
| --- | --- |
| `settings.display` | 缺失或无效值使用自动选屏，`pointer` 表示跟随鼠标，UUID 表示固定屏幕。临时断开不会覆盖选择。 |
| `settings.hoverMode`、`settings.showStatusItem` | 默认紧凑提示、显示图标。关闭悬停时保留菜单入口。 |
| `settings.hoverDelay`、`settings.hideDelay` | 单位为毫秒，无效值分别回退到 0 和 500。 |
| `settings.leading`、`settings.trailing` | 缺失为自动，空串为默认提示，其他值为模块 ID。 |
| `modules.enabledOverrides`、`modules.order` | 显式开关与用户排序。新模块排在已排序模块之后。 |
| `modules.sharedCards.v1` | 按共享 ID 存储已确认的卡片数据，启动时重新校验，最多 24 张。 |
| `modules.removed` | 已移除的随附模块 ID，下次启动跳过实例创建。 |
| `modules.options.<模块 ID>` | 独立模块的 Codable 配置。重置时仅移除此键。业务数据由模块自行管理。 |
| `modules.data.quick-access.entries` | 常用入口列表，只存选定的本机路径与标识，独立于显示偏好。 |
| `pages.count`、`pages.assignments` | 1–6 页，内部索引从 0 开始。缩减页数会把被移除页面的模块并入末页。 |
| `pages.remember`、`pages.last` | 默认每次从首页开始。用户启用记忆后恢复上次浏览页。 |

登录项状态由 `SMAppService.mainApp` 管理，应用激活或进入设置时重新读取。窗口位置单独通过 AppKit 自动保存。`--example-module` 才注册开发样例，保留它已有的开关与分配记录。

## 投放与拖出

1. [FileTransfer](../Sources/NotchBase/Core/FileTransfer.swift)按类型匹配已启用的接收模块，优先当前页，再按用户顺序选择。文件优先于文字。纯文本接收要求单条、非全空白，UTF-8 不超过 64 KiB。
2. 隐藏或紧凑时，临近唤起区的拖动会准备非激活窗口。展开时复用已有窗口。面板与临时接收区分别高于状态栏一层和两层，低于系统拖动图像。只在 AppKit 确认允许复制且命中接收区后显示提示。
3. [FileDropController](../Sources/NotchBase/Core/FileDropController.swift)记录会话编号、类型与接收对象。准备成功后，即使指针移开也根据当前拖动信息交付。接收者或类型发生变化时拒绝，避免转交其他模块。已交付的序号不能再次交付。只在拖动期间检查遗失的结束事件。
4. [文件中转](../Sources/NotchBase/BuiltIn/FileShelfModule.swift)按本机路径去重并暂存引用。原生拖出仅提供复制操作。拖出期间禁止投给自己，取消时保留条目。可选的成功移除只清理引用，不删除原件。底座不读取通用剪贴板，也不记录文件清单或投放原文。

## 构建边界

标准构建只编译 `Sources/NotchBase/` 和 `SDK/Sources/NotchBaseSDK/` 下的宿主及 SDK 源码，链接固定版本的 DynamicNotchKit 和 SwiftTerm。只在 `--local` 构建中收集 `LocalModules/Sources/` 与 `LocalModules/Cards/`，生成临时的 `LocalCardCatalog` 并启用 `NOTCHBASE_LOCAL`，产物单独存放在 `build/local/`，带有 `NotchBaseLocalBuild` 标记。模块在同一进程运行，请只接入可信代码。

[构建脚本](../scripts/build_app.sh)优先使用完整 Xcode 的 SwiftPM。命令行兼容构建从固定提交导出临时副本，用 `EnvironmentKey` 替换 `@Entry`，移除 `#Preview` 并适配 `onChange`。[终端兼容脚本](../scripts/build_terminal.sh)导出固定提交并生成上游构建插件的版本常量，按提交、脚本、目标和工具链缓存编译结果。两条路径都校验依赖版本。标准构建输入摘要用于发现过期构建，下载件另有 SHA-256，详见[测试与发布](RELEASING.md)。

## 诊断

```bash
open build/NotchBase.app --args --verbose --show-panel
log show --last 2m --predicate 'subsystem == "dev.notchbase.app"' --style compact
```

启动参数只作用于新进程。`--settings` 打开设置，`--show-panel=compact` 固定紧凑态，`--show-panel` 固定展开态。诊断日志默认关闭，`--verbose` 或 `NOTCHBASE_LOG=1` 可打开。对照 `request hidden`、`settled hidden` 和采样停止日志排查窗口收尾。
