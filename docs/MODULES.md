# 模块开发指南

[首页](../README.md) · [架构与决策](ARCHITECTURE.md) · [测试与发布](RELEASING.md)

NotchBase 用一个 Swift 对象表示一张卡片。提供标题、SF Symbols 图标和一个 SwiftUI 视图就能显示内容。宿主负责窗口、卡片外观、排序、分页和启停。每个模块可以按需提供紧凑指示、独立设置、拖放接收、快捷操作和编辑界面。

只想分享时钟、文本模板或网页入口？[写一张共享卡片](INSTALL-MODULES.md#自己写一张卡片)即可在标准版直接导入。以下内容适用于需要运行 Swift 代码的模块。

**支持范围**　NotchBaseSDK 1.0 使用 Swift 6，最低系统为 macOS 14。模块随应用编译，在宿主进程内执行，共享应用的访问权限。只编入你信任的源码。1.0 不提供运行时加载、隔离沙箱或签名插件商店。

## 分享给其他用户

面向使用者的完整步骤见[安装别人分享的模块](INSTALL-MODULES.md)。发布源码时，请附上兼容的 NotchBase 版本、需要放进个人目录的文件、可直接使用的注册行，以及验证成功的操作。列出所需权限、网络访问、本地存储及卸载后的保留规则。若有额外依赖或资源，说明怎样链接和打包。

请使用带作者或项目名的稳定 ID。随附模块的 ID 即使已移除也保留，重复注册返回 `false`。通过 `register` 接入的模块有启停开关，从个人版移除源码需要重新构建。宿主的随附模块目录不属于 SDK 接口。

## 先运行示例

[字符统计](../Examples/SelectionCard/Sources/SelectionCard/SelectionCard.swift) 是单独的示例包，演示用户主动拖入文字、从快捷操作打开编辑窗口、短暂显示结果。它仅在内存中记录字符数，停用时清空。标准版不注册这张卡片。

在仓库根目录运行独立测试。脚本先分别编译 SDK、示例和测试入口，再通过模拟宿主检查公开接口。它不下载窗口库，也不启动 NotchBase。

```bash
./scripts/test_sdk.sh
```

推荐将示例放进 `LocalModules/Cards/SelectionCard/`，按[自动注册步骤](INSTALL-MODULES.md#安装-swift-源码)构建。文件夹名选择具有无参初始化的类型名。多个模块分别建目录，不需要编写注册行。

### 使用手写入口

如果需要构造参数或要保留旧入口，也可以选择下面的方式。不要同时通过两个方式放入同一份源码。

```bash
mkdir -p LocalModules/Sources
cp -n Examples/SelectionCard/Sources/SelectionCard/SelectionCard.swift LocalModules/Sources/
```

在 `LocalModules/Sources/LocalModules.swift` 中注册它。如果该文件已有入口，只在 `register(in:)` 中添加一行 `registry.register(SelectionCard())`，保留其他注册项。

```swift
@MainActor
enum LocalModules {
    static func register(in registry: ModuleRegistry) {
        registry.register(SelectionCard())
    }
}
```

先保存文件中转等临时内容，退出已运行的实例，再试用个人版。

```bash
./scripts/build_app.sh --local
open build/local/NotchBase.app --args --settings
```

1. 在「模块与页面」启用「字符统计」，点「预览面板」。
2. 拖入一段选中的文字，确认提示指向「字符统计」后松手。面板会定位到卡片。
3. 在设置窗口按 ⌘K，选择该模块的「输入文字…」，试用编辑窗口。也可选择「显示统计」短暂查看结果。

若同时启用了「文字暂存」，先切到样例所在页并将样例排在其他文字接收者之前。投放提示中的卡片名称决定本次交付目标。

普通 `./scripts/build_app.sh` 和根目录的 `swift build` 都不加载 `LocalModules/`。注册入口由个人版宿主提供，外部模块包本身无需导入 `ModuleRegistry`。

## 在独立包中开发

[SDK/Package.swift](../SDK/Package.swift) 可作为单独的 SwiftPM 本地依赖，只使用系统框架。完整工具链可以在仓库根目录运行以下命令。

```bash
swift build --package-path SDK
swift build --package-path Examples/SelectionCard
```

参考[示例清单](../Examples/SelectionCard/Package.swift)。外部项目将相对路径替换为本地检出的 `NotchBase/SDK` 路径。依赖名 `SDK` 取自文件夹名，产品和导入名均为 `NotchBaseSDK`。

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

[仓库根清单](../Package.swift) 也导出同一份 `NotchBaseSDK` 源码，适合已经依赖整个项目的构建。两条路径选用一条即可。要只构建接口、避免解析应用的其他依赖，选独立的 `SDK/`。

### 编写自己的卡片

下面的最小示例同时兼容独立 SDK 和个人版命令行构建。两条应用构建路径都会链接独立 SDK。条件导入也能兼容单目标测试。复制到个人目录后，像前面一样注册 `ClockModule()`。

```swift
import SwiftUI
#if canImport(NotchBaseSDK)
import NotchBaseSDK
#endif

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

个人版会自动收集 `LocalModules/Cards/` 的规范子目录，手写入口仍可使用 `LocalModules/Sources/` 下的 Swift 文件。示例只依赖 SDK 和系统框架。带有其他依赖或资源的模块需要在自己的宿主构建中显式链接和打包。

## 接口和生命周期

公开协议以 [ModuleAPI.swift](../SDK/Sources/NotchBaseSDK/ModuleAPI.swift) 为准。宿主在主执行器上调用模块，注册表持有模块实例。耗时工作放到独立任务或服务，完成后回到主执行器更新界面。

| 接口 | 约定 |
| --- | --- |
| `id` | 唯一、稳定、非空的字符串。开关、顺序、页面和指示都依赖它。建议用带前缀的标识，例如 `example.local-time`。 |
| `title`、`icon`、`summary` | 名称、SF Symbols 图标名和可选说明。 |
| `isEnabledByDefault` | 默认 `true`。涉及额外授权或敏感内容的模块建议默认关闭。用户已有的选择优先。 |
| `makeExpandedView()` | 返回卡片主体，宿主绘制标题、图标、背景和边距。 |
| `makeCompactLeadingView()`、`makeCompactTrailingView()` | 默认 `nil`。布局解析和设置预览可能多次请求视图，不要在这里订阅通知、读文件或启动任务。 |
| `activationDidChange(isActive:)` | 注册时收到初始状态，随后跟随开关。停用时释放资源。 |
| `panelVisibilityDidChange(isVisible:)` | 卡片或紧凑指示实际展示时启动持续任务。翻离、隐藏、取消指示或停用时暂停。 |

从紧凑态切换到展开态，若模块一直可见就不会重复启动。设置预览不启动模块，需考虑无数据占位。视图可能随翻页而销毁，跨页状态放在模块的 `ObservableObject` 中。`start()` 应防止重复订阅，`stop()` 应能重复调用，取消计时、通知和异步任务。完整实现见 [CPU 与内存](../Sources/NotchBase/BuiltIn/SystemMonitorModule.swift)。

## 独立设置

实现 `ConfigurableModule` 的 `makeSettingsView() -> AnyView` 和 `restoreDefaults()`。宿主提供设置入口、标题和恢复默认操作。即使模块停用也可以修改设置，打开设置时不要启动后台工作。

[ModuleSettingsStore](../SDK/Sources/NotchBaseSDK/SettingsStore.swift) 将可编码、可比较的配置保存到 `modules.options.<模块 ID>`。以下片段用于 `ObservableObject` 模块，设置视图通过 `@ObservedObject` 观察模块，可以绑定 `$model.options.showsLabel`。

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

配置缺失或无法解码时会回退到初始值。保存初始值会移除该键，不影响其他模块、开关、页面和顺序。新增必填字段时应提供向后兼容的解码逻辑。不要把凭据、投放内容或长期业务数据写入偏好。

## 快捷操作与宿主请求

实现 `ModuleActionProviding`，从 `moduleActions` 返回当前可执行的操作。读取属性时不应产生副作用。每项操作使用模块内稳定、唯一的 `id`，加上简短的动词标题、图标和主执行器闭包。宿主可反复获取列表，闭包建议弱引用模块。

```swift
var moduleActions: [ModuleAction] {
    [ModuleAction(id: "show", title: "显示统计", icon: "eye") { [weak self] in
        self?.host?.reveal(for: .seconds(3))
    }]
}
```

应用内置的[文字暂存](../Sources/NotchBase/Extras/TextShelfModule.swift)与[项目终端](../Sources/NotchBase/Extras/TerminalModule.swift)还通过卡片内的 `performModuleAction` 触发同一套操作。该环境值属于应用内部实现。独立 SDK 模块使用公开的快捷操作接口。

需要控制展示的模块再实现 `HostedModule`。通过 `connect(to:)` 获取与当前模块绑定的 `ModuleHost`，保存在 `private weak var host: (any ModuleHost)?` 中。每次请求都应允许宿主拒绝。

| 请求 | 交互约定 |
| --- | --- |
| `reveal(for:)` | 短暂展示当前模块所在页面，最多 10 秒。停用、拖放或与固定页面冲突时可能返回 `false`。 |
| `presentEditor(title:content:)` | 仅在用户触发快捷操作的同步调用内请求。编辑内容由独立窗口承载，可获取键盘焦点。已有同一模块的编辑器时会置前原窗口，返回 `false`，不替换草稿。其他模块正在编辑时会拒绝申请。 |
| `dismissEditor()` | 提交或取消后关闭此模块的编辑窗口。 |

普通卡片不获取键盘焦点。不要在悬停、自动刷新、拖放回调或延时任务中请求输入焦点。[字符统计](../Examples/SelectionCard/Sources/SelectionCard/SelectionCard.swift) 展示了如何让用户明确触发编辑，并在提交后短暂显示结果。

## 文件和文本投放

接收者只在用户松手、系统完成交付时取得内容。成功接收时返回 `true`，拒绝时返回 `false`，不要部分修改状态。宿主先按类型匹配已启用的模块，优先选当前页，再按用户顺序查找其他页。一次投放只交给提示中展示的目标。目标停用后取消交付。

| 协议 | 交付内容 |
| --- | --- |
| `FileDropReceiving.receiveFiles(_:)` | 本机文件或文件夹的 `[URL]`，同一路径只保留一次。遇到同时提供文件和文本的拖动时，优先按照文件处理，不会把路径降级转交文字模块。 |
| `TextDropReceiving.receiveText(_:)` | 单个纯文本条目，按 UTF-8 编码上限为 64 KiB。空白内容被拒绝，其余文本保留原来的首尾空白。 |

无对应接收者时不唤起投放区。请只处理用户明确投放的内容，避免读取通用剪贴板、记录原文或自行将文字解释为文件路径。文件可能在投放后移动、改名或失效，实际使用时需再次检查。

## 界面与兼容边界

- 卡片提供自然尺寸。面板宽 380 pt，卡片左右各留 13 pt。单张卡片主体建议低于 200 pt，内容过高由面板统一滚动。避免无尺寸的 `GeometryReader` 占满主轴。
- 每侧紧凑指示占 16 × 16 pt。自动模式按用户排序取本侧首个可用指示。模块停用后回退到默认标记。状态变化应有文字、图标或勾选等提示，纯图标按钮添加 `accessibilityLabel`。
- 宿主统一负责开合、翻页和卡片高度变化。外部模块可用 SwiftUI 提供局部反馈并尊重系统减弱动态效果。用稳定标识维护列表，不依赖动画完成时机处理业务。
- [FileDragHandle](../Sources/NotchBase/UI/FileDragHandle.swift)、`PanelSession`、`ModuleRegistry`、`.animateChange` 等属于应用内部实现。编入应用目标的卡片可参考[文件中转视图](../Sources/NotchBase/BuiltIn/FileShelfView.swift) 的拖出处理。独立 SDK 消费者只应依赖公开接口。
- 1.x 的兼容目标是上述公开 Swift 源码接口。升级时用匹配的 SDK 与应用重新编译。宿主内部类型和编译后的二进制不在兼容范围内。0.3.2 的个人模块可保留原标识、配置键与注册方式，命令行构建会自动编译并链接 SDK。

## 提交前检查

1. 运行 `./scripts/test_sdk.sh`、`./scripts/test.sh` 和 `./scripts/build_app.sh --local`。涉及窗口和投放时补做[集成测试](RELEASING.md)。
2. 调整开关、页面与顺序，确认重开后保留选择。检查紧凑预览、空页、长内容和各显示器上的表现。
3. 检查快速开合、翻页与停用后没有遗留监听或重复计时。模拟宿主拒绝展示或编辑，验证原有内容不会丢失。
4. 在访达实测单项、多项、取消和拖出。对接系统服务时使用模拟对象与隔离偏好，避免测试修改其他应用或用户设置。
