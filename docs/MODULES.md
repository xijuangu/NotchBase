# Swift 模块开发指南

[首页](../README.md) · [Windows 模块开发](WINDOWS-MODULES.md) · [架构与决策](ARCHITECTURE.md) · [测试与发布](RELEASING.md)

一张卡片对应一个 Swift 对象。提供稳定的 ID、标题、SF Symbols 图标和 SwiftUI 视图，就能在面板上展示内容。宿主处理外观、窗口、排序和分页。按需实现其他协议，就能添加独立设置、拖放、快捷操作和编辑窗口。

要分享时钟、文字模板或网页入口，可直接[编写共享卡片](INSTALL-MODULES.md#自己写一张卡片)。下面用「字符统计」演示如何用 Swift 接收文字、打开编辑器并展示结果。

**编写可安装的模块**　使用 Swift 6 和 macOS 14 以上的 SDK。[下载独立开发包](NATIVE-MODULES.md)，把示例换成你的 Swift 文件。模块在 NotchBase 进程中运行，拥有相同权限。分享时请写明需要的权限和数据用途。

想从空目录开始，可用[开发包命令](NATIVE-MODULES.md#从独立开发包开始)创建项目。`dev` 提供展开、紧凑、设置和隐藏预览，`test` 验证从加载到停用的回调。Mac 上这两个命令使用各自的临时偏好域。写入普通文件或访问网络仍使用当前用户权限。

## 先运行示例

在仓库根目录可以直接打包「字符统计」。

```sh
bash SDK/build_plugin.sh --type SelectionCard --id example.selection-count \
  --title 字符统计 --author NotchBase --version 1.0.0 \
  --summary 统计拖入或手动输入的文字，仅保留字符数 -o SelectionCard.notchplugin \
  Examples/SelectionCard/Sources/SelectionCard/SelectionCard.swift
```

双击 `SelectionCard.notchplugin`，按[安装指南](INSTALL-MODULES.md#安装原生模块)确认后输入文字试用。

在仓库根目录也可以执行独立测试。脚本分别编译 SDK、[字符统计](../Examples/SelectionCard/Sources/SelectionCard/SelectionCard.swift) 和测试入口，通过模拟宿主检查公开接口。

```bash
./scripts/test_sdk.sh
```

## 随个人版编译的可选流程

拥有自定义构造参数或需要把多份依赖一起编入宿主时，可以使用个人版。已通过文件安装该模块的读者，可跳到[实现模块](#编写自己的卡片)。

### 自动注册

把源文件放进以模块类型命名的文件夹。构建脚本会生成 `registry.register(SelectionCard())`。

```bash
mkdir -p LocalModules/Cards/SelectionCard
cp -n Examples/SelectionCard/Sources/SelectionCard/SelectionCard.swift LocalModules/Cards/SelectionCard/
```

每张卡片单独建目录，放一层 `.swift` 文件，并提供无参初始化方法。文件名在个人模块和宿主源码之间也须保持唯一。详细要求见[安装 Swift 源码](INSTALL-MODULES.md#安装-swift-源码)。

### 使用手写入口

模块需要构造参数，或项目已有手写注册逻辑时，可以改用 `LocalModules/Sources/`。每份源码放在一种注册目录中即可。已按上一步放置示例的读者可直接[构建并试用](#构建并试用)。

```bash
mkdir -p LocalModules/Sources
cp -n Examples/SelectionCard/Sources/SelectionCard/SelectionCard.swift LocalModules/Sources/
```

在 `LocalModules/Sources/LocalModules.swift` 注册模块。已有入口时，只需在原来的 `register(in:)` 中追加一行 `registry.register(SelectionCard())`。

```swift
@MainActor
enum LocalModules {
    static func register(in registry: ModuleRegistry) {
        registry.register(SelectionCard())
    }
}
```

### 构建并试用

保存正在编辑的内容，退出已运行的 NotchBase，再启动个人版。

```bash
./scripts/build_app.sh --local
open build/local/NotchBase.app --args --settings
```

1. 在「模块与页面」启用「字符统计」。单页时点「预览面板」，多页时点所在页组的「预览」。
2. 如果同页还启用了「文字暂存」，先将「字符统计」移到它前面。拖动一段选中的文字，确认提示指向「字符统计」后松手。
3. 在设置窗口按 ⌘K，选择「输入文字…」，输入后点「统计」。点「显示统计」可再次查看结果。

示例在内存里保存字符数，停用时清空。标准版与个人版共享本机偏好和暂存列表，个人源码由 `--local` 构建加载。添加或移除源码后重新构建个人版。

## 编写自己的卡片

将下列代码存为 `ClockModule.swift`，用独立开发包编译。沿用个人版的项目也可将文件放入 `LocalModules/Cards/ClockModule/`。卡片通过 `TimelineView` 每分钟更新一次时间。

```swift
import SwiftUI
import NotchBaseSDK

@MainActor
public final class ClockModule: NotchModule {
    public let id = "example.local-time"
    public let title = "本地时间"
    public let icon = "clock"

    public init() {}

    public func makeExpandedView() -> AnyView {
        AnyView(TimelineView(.everyMinute) { context in
            Text(context.date, style: .time)
                .font(.title2.monospacedDigit())
                .frame(maxWidth: .infinity, alignment: .leading)
        })
    }
}
```

在开发包的 `macOS` 目录打包这份文件。

```sh
bash build_plugin.sh --type ClockModule --id example.local-time --title 本地时间 \
  --author Example --version 1.0.0 -o Clock.notchplugin ClockModule.swift
```

## 在独立包中开发

[SDK/Package.swift](../SDK/Package.swift) 提供独立的 SwiftPM 产品 `NotchBaseSDK`，依赖 macOS 系统框架。在仓库根目录运行以下命令可分别构建 SDK 和示例。

```bash
swift build --package-path SDK
swift build --package-path Examples/SelectionCard
```

在自己的 `Package.swift` 中参考[示例清单](../Examples/SelectionCard/Package.swift)，将相对路径换成本地的 `NotchBase/SDK` 路径。参数 `package: "SDK"` 对应文件夹名称，导入名为 `NotchBaseSDK`。

```swift
dependencies: [
    .package(path: "../../SDK")
],
targets: [
    .target(
        name: "SelectionCard",
        dependencies: [.product(name: "NotchBaseSDK", package: "SDK")]
    )
]
```

已依赖整个项目的构建也可从[根清单](../Package.swift) 引用同一份 SDK。个人版自动注册脚本收集 Swift 源码，额外的依赖和资源需要在宿主构建中显式链接和打包。

## 接口和生命周期

宿主在主执行器上调用 [NotchModule](../SDK/Sources/NotchBaseSDK/ModuleAPI.swift)。注册表持有模块实例，SwiftUI 视图可能随翻页重建。将跨页状态放进模块的 `ObservableObject`，耗时工作交给后台任务或独立服务，完成后回主执行器更新界面。

| 接口 | 约定 |
| --- | --- |
| `id` | 使用带作者或项目前缀的稳定、非空标识，如 `example.local-time`。开关、顺序、页码和紧凑提示都用它索引。随附模块移除后仍保留 ID，重名注册返回 `false`。 |
| `title`、`icon`、`summary` | 名称、SF Symbols 图标名和可选说明。 |
| `isEnabledByDefault` | 默认 `true`。建议将需要额外授权或处理敏感内容的模块设为 `false`。已保存的选择优先。 |
| `makeExpandedView()` | 返回卡片主体。宿主绘制标题、图标、背景和边距。 |
| `makeCompactLeadingView()`、`makeCompactTrailingView()` | 默认 `nil`。宿主处理点按、翻页和滚动定位。设置预览和布局计算会多次请求视图，按现有数据渲染即可。 |
| `activationDidChange(isActive:)` | 注册时收到初始状态，随后跟随开关。停用时释放资源。 |
| `panelVisibilityDidChange(isVisible:)` | 卡片或紧凑提示可见时开始采样和订阅。两者都隐藏时暂停。 |

从紧凑态切到展开态时，一直可见的模块持续运行。设置里的紧凑提示样例使用现有数据，点按「预览」则展开真实面板并触发可见性回调。参考 [CPU 与内存](../Sources/NotchBase/SystemMonitor/SystemMonitorModule.swift) 的 `startSampling()` 和 `stopSampling()`，让启停方法可重复调用，停止时取消计时器、通知和异步任务。

### 让卡片随可见范围更新

完整内容滚出当前页的可见范围时也会收到隐藏回调。把计时、采样等工作放在模型中，由可见性变化控制刷新。视图可能为布局测量创建多次，避免在 `makeExpandedView()` 中启动任务。单独选择缺少紧凑视图的模块时，宿主显示可点的图标，此时纯图标无需启动卡片的定时刷新。

[ModuleUI](../SDK/Sources/NotchBaseSDK/ModuleUI.swift) 提供数值、状态、按钮、进度条和小型进度环。[轻计时](../SDK/Examples/FocusLab/Module.swift)用连续时钟保存截止时刻。可见时更新秒数，隐藏时只安排截止任务，停用时取消。到点后更新模型，再请求短暂展示。用户固定面板、编辑内容或处于全屏时保留完成状态，供稍后查看。

### 让任务进度出现在顶部

| 希望用户看到什么 | Swift 入口 |
| --- | --- |
| 平时的状态 | 按需提供左右紧凑视图。用户选择显示位置，视图跟随模块状态更新 |
| 一次任务的进展与结果 | 声明 `compactNotices`，遵循 [CompactNoticeProviding](../SDK/Sources/NotchBaseSDK/CompactNotice.swift)。在 `connect(to:)` 弱引用 `host as? any CompactNoticeHost`。进度复用句柄，完成或失败另发一条。停用时释放句柄和引用 |
| 卡片或紧凑内容需要更多空间 | 声明 `moduleLayout`，遵循 [ModuleLayoutProviding](../SDK/Sources/NotchBaseSDK/ModuleLayout.swift)。在 `idealSize(in:)` 区分四种位置，在 `layoutDidChange(_:)` 读取实际尺寸。标准卡片内容宽约 354 pt |

后两项从 2.6.0 起可分别使用。从 2.9.0 起，通过 `CompactNoticeDelivery` 指定 `.progress` 或 `.result`。进度显示在紧凑区或标题里。结果在刘海下方或标题下方展示，并保留在「最近通知」。日常提醒只需提交紧凑通知，`reveal(for:)` 用在需要请求展开整页的场景。

读[传输助手源码](../SDK/Examples/Transfer/Module.swift)，再试试[两条通知的命令行练习](../SDK/skills/notchbase-module-dev/references/notices.md#给示例加可测试的操作)与[按实际宽度增减内容](../SDK/skills/notchbase-module-dev/references/layout.md#写进自己的入口类)。

## 独立设置

实现 `ConfigurableModule` 的 `makeSettingsView() -> AnyView` 和 `restoreDefaults()`。宿主提供设置入口、标题和恢复默认操作。用户在主设置里可以调整已停用模块，后台工作跟随模块生命周期启动。2.9.0 起，模块还可遵循 `HostedModule` 保存宿主弱引用，在可见卡片的点击事件中调用 `(host as? any ModuleSettingsHost)?.requestSettings()`。只请求自己的设置，返回 `false` 时保留当前界面。

[ModuleSettingsStore](../SDK/Sources/NotchBaseSDK/SettingsStore.swift) 把配置写到 `modules.options.<模块 ID>`。下面的片段适用于 `ObservableObject` 模块，设置视图可用 `@ObservedObject` 观察它并绑定 `$model.options.showsLabel`。

```swift
struct Options: Codable, Equatable {
    var showsLabel = true
}

private let store: ModuleSettingsStore<Options>
@Published var options: Options {
    didSet { store.save(options) }
}

init(defaults: UserDefaults = .standard) {
    let store = ModuleSettingsStore(id, initial: Options(), defaults: defaults)
    self.store = store
    self.options = store.load()
}

func restoreDefaults() { options = store.initial }
```

配置缺失或解码失败时使用初始值，保存初始值会清除此键。新增字段时在 `init(from:)` 中为缺失字段提供默认值，保留旧配置里已有的选择。偏好用于模块选项，业务数据单独管理，凭据交给钥匙串。

## 快捷操作与宿主请求

实现 `ModuleActionProviding`，从 `moduleActions` 返回当前可执行的操作。各项使用模块内唯一且稳定的 ID、简短的动词标题和图标。宿主可能多次读取列表，把执行逻辑放在主执行器闭包中，弱引用模块。

```swift
var moduleActions: [ModuleAction] {
    [ModuleAction(id: "show", title: "显示统计", icon: "eye") { [weak self] in
        self?.host?.reveal(for: .seconds(3))
    }]
}
```

需要展示面板或打开编辑器时，实现 `HostedModule`，在 `connect(to:)` 中将宿主存入 `private weak var host: (any ModuleHost)?`。示例见[字符统计](../Examples/SelectionCard/Sources/SelectionCard/SelectionCard.swift)。

| 请求 | 交互约定 |
| --- | --- |
| `reveal(for:)` | 短暂展示模块所在页面。传入大于零的时长，实际展示 1–10 秒。模块停用、拖放进行中或与固定页面冲突时返回 `false`。 |
| `presentEditor(title:content:)` | 在用户触发快捷操作的同步回调中申请独立编辑窗口。新窗口创建成功时返回 `true`。已有编辑器时返回 `false`，保留原草稿。若属于本模块，还会将原窗口置前。 |
| `dismissEditor()` | 提交或取消后关闭本模块的编辑窗口。 |

普通卡片保留前台应用的键盘焦点，文字输入交给独立编辑窗口。从 2.5 起，原生模块可以从展开卡片的按钮直接发起快捷操作。在清单的 `capabilities` 中加入 `actions`，在 SwiftUI 视图声明 `@Environment(ModuleAction.perform) private var perform`。按钮调用 `perform("edit")`，对应操作在回调内同步请求编辑器。宿主会重新查找当前可用的操作。见[可复制的 Swift 片段](../SDK/README.md#在-mac-的卡片上输入文字)。

## 文件和文本投放

宿主按类型匹配已启用的接收者，优先选择当前页，再按用户顺序查找其他页。松手后，系统交付给提示中的目标。若目标已经停用则取消交付。先验证整批内容，再更新状态并返回 `true`。拒绝时保留原状态并返回 `false`。

| 协议 | 交付内容 |
| --- | --- |
| `FileDropReceiving.receiveFiles(_:)` | 本机文件或文件夹的 `[URL]`，按路径去重。拖动同时提供文件和文字时，按文件处理。 |
| `TextDropReceiving.receiveText(_:)` | 单条纯文本，UTF-8 上限 64 KiB。内容须包含非空白字符，保留原有首尾空白。 |

以回调参数作为内容来源。日志记录处理结果，原文和路径留在模块内。文件可能在投放后移动、改名或离线，实际使用前请再次检查。

## 关闭编辑器和恢复内容

从 2.10.0 开始，可用 [`ModuleWithTemporaryWork`](../SDK/Sources/NotchBaseSDK/ModuleLifecycle.swift) 分别说明关闭编辑器、停用和退出的影响。用户取消后保留输入。保存失败时让编辑器继续显示原稿，确认写入后再调用 `dismissEditor()`。需要清理短暂反馈时，用 `PageExitObserving` 区分离开页面和在页内滚动。

普通停用会保留模块实例，更新和重新安装会替换它。如果实例里还有只存在于内存中的内容，用 `replacementWarning` 告诉用户如何保存或清空。用户确认安装时，宿主会检查已加载的实例，包括本次运行中已停用的模块。返回提示时保留旧版，用户处理后可重新导入。默认返回 `nil`，已启用模块的编辑器和停用提醒仍然有效。

[草稿示例](../SDK/Examples/Draft)包含恢复、清理和关闭保护。在开发包的 `macOS` 目录运行 `python3 module.py dev Examples/Draft --trust`。在标准版保存一段测试文字后重开，修改内容并按 ⌘W，再取消关闭。移除前用 `ShelfRestoring` 说明会清理哪些本机副本，清理失败时返回 `false` 供用户重试。[完整步骤](../SDK/skills/notchbase-module-dev/references/authoring.md#在-mac-上保护草稿和拖出文件)

## 界面与兼容性

- 标准面板内容宽 380 pt，卡片左右各留 13 pt。卡片可按[自适应布局](NATIVE-MODULES.md#自适应布局)申报理想宽高，同页按实际分配的内容宽度重排。内容过高时由面板滚动。使用 `GeometryReader` 时指定高度。
- 每侧紧凑指示默认占 16 × 16 pt。模块可用 `ModuleLayoutProviding` 申请更宽的内容区。自动模式按用户顺序选择本侧首个可用指示。模块停用后回退到默认标记。用文字、图标或勾选显示状态，给纯图标按钮添加 `accessibilityLabel`。
- 宿主管理开合、翻页和卡片高度变化。局部反馈用 SwiftUI 动画并尊重系统减弱动态效果。为列表项提供稳定标识，让业务更新独立于动画时序。
- 请用匹配目标宿主版本的 SDK 编译模块。使用其他版本前，先在目标版本验证二进制加载和可选能力。从 2.10.0 起，可直接使用 SDK 的 `FileDragHandle`、`AdaptiveCardModule`、`IslandMotion` 及 `.animateChange`。面板会话和注册表由应用管理。可参考[文件中转视图](../Sources/NotchBase/FileShelf/FileShelfView.swift)。

## 分享给其他用户

优先提供打包好的 `.notchplugin`、校验值、平台、兼容版本和一个可验证安装成功的操作。说明所需权限、网络访问、本地存储及移除后的保留规则。有额外依赖或资源时，附上链接和打包步骤。可将[安装指南](INSTALL-MODULES.md)一并发给使用者。

## 提交前检查

用[独立开发包](NATIVE-MODULES.md#从独立开发包开始)创建项目后，在开发包的 `macOS` 目录运行以下命令。将 `../Water` 换成项目路径。先审阅源码，确认可以用当前账户运行后再加 `--trust`。

```sh
python3 module.py check ../Water
python3 module.py test ../Water --trust
python3 module.py pack ../Water
```

用标准版安装项目目录中生成的 `.notchplugin`，再按模块功能检查实际操作。

1. 将卡片移到空页，测试排序、停用和恢复。核对设置与面板顺序一致，重开后保留选择。检查紧凑提示、长内容和多屏布局。
2. 快速开合、翻页和停用，核对监听器和计时器数量。模拟展示或编辑请求被拒，检查原有内容是否保留。
3. 支持拖放时，在访达实测单项、多项、取消和拖出。

维护 NotchBase 源码时，在仓库根目录运行 `./scripts/test.sh`。涉及窗口或投放时补做[集成测试](RELEASING.md)。维护个人版时另用 `./scripts/build_app.sh --local` 构建。
