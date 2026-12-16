# 模块开发指南

[返回首页](../README.md) · [架构与决策](ARCHITECTURE.md)

一个模块提供一张卡片和可选的紧凑指示。模块随应用编译，实现 `NotchModule` 后，在个人构建入口集中注册。排序、分配页面、启停、持久化和外观由底座处理。

标准版的[注册入口](../Sources/NotchBase/BuiltIn/BuiltInModules.swift)只有两个基础模块。可以参考 [CPU 与内存](../Sources/NotchBase/BuiltIn/SystemMonitorModule.swift) 的按需采样和独立设置，或对照 [文件中转](../Sources/NotchBase/BuiltIn/FileShelfModule.swift) 与[文件列表视图](../Sources/NotchBase/BuiltIn/FileShelfView.swift) 实现文件收发。个人扩展使用独立的注册入口，无需修改这些文件。

## 加一张卡片

在仓库根目录建立 `LocalModules/Sources/`，新建 `ClockModule.swift`。这个目录默认由 Git 忽略，只参与个人构建。

```swift
import SwiftUI

@MainActor
final class ClockModule: NotchModule {
    let id = "clock"
    let title = "本地时间"
    let icon = "clock"
    let summary = "按系统格式显示当前时间"
    let isEnabledByDefault = false

    func makeExpandedView() -> AnyView {
        AnyView(
            TimelineView(.everyMinute) { context in
                Text(context.date, style: .time)
                    .font(.title2.monospacedDigit())
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        )
    }

    func makeCompactTrailingView() -> AnyView? {
        AnyView(Image(systemName: "clock"))
    }
}
```

在同一目录新建 `LocalModules.swift`。如果已有注册入口，只追加 `registry.register(ClockModule())`，保留其他注册项。

```swift
@MainActor
enum LocalModules {
    static func register(in registry: ModuleRegistry) {
        registry.register(ClockModule())
    }
}
```

在仓库根目录构建。先退出其他正在运行的版本，再打开本机版的设置。

```bash
./scripts/build_app.sh --local
open build/local/NotchBase.app --args --settings
```

在「模块与页面」中启用「本地时间」，点击预览。个人构建使用命令行编译器。标准构建不读取个人目录，`swift build` 也不会加载它。只想了解最小接口时，可查看 [ExampleModule.swift](../Sources/NotchBase/Modules/ExampleModule.swift)。通过 `--example-module` 启动后才会注册这个开发样例。

## 接口和生命周期

以 [NotchModule.swift](../Sources/NotchBase/Modules/NotchModule.swift) 为准。协议运行在主执行器，注册表持有模块实例。耗时工作放在异步服务中，界面状态回到主执行器更新。

| 接口 | 约定 |
| --- | --- |
| `id` | 唯一、稳定的字符串。启用、顺序、页面、固定指示都依赖它。更名时需要迁移旧值。 |
| `title`、`icon`、`summary` | 名称、SF Symbol 和设置里的简短说明。说明默认留空。 |
| `isEnabledByDefault` | 默认 `true`。涉及额外授权或持续工作的模块可默认关闭。用户已有选择优先。 |
| `makeExpandedView()` | 返回卡片内容，外壳统一绘制标题、图标、背景和边距。 |
| `makeCompactLeadingView()`、`makeCompactTrailingView()` | 默认返回 `nil`。系统会在布局解析和设置预览时多次调用，避免在这里订阅通知、读文件或启动任务。 |
| `activationDidChange(isActive:)` | 注册时收到初始状态，随后跟随开关。禁用时清理资源。 |
| `panelVisibilityDidChange(isVisible:)` | 当前页或实际选中的紧凑槽位需要此模块时为 `true`。翻离、隐藏、取消指示或禁用后为 `false`。 |

紧凑态切到展开态，若模块依然可见，不会重复启动。仅在设置中展示指示预览不会启动模块，需为无数据状态设计合理占位。模块视图可能随翻页销毁，把跨页状态放在模块的 `ObservableObject` 中。

### 监听和轮询

持续工作跟随可见性，停止操作要允许重复调用。

```swift
func panelVisibilityDidChange(isVisible: Bool) {
    if isVisible { start() } else { stop() }
}

func activationDidChange(isActive: Bool) {
    if !isActive { stop() }
}
```

在 `start()` 里防止重复订阅，在 `stop()` 里取消任务、移除通知、清空旧采样基线。用户已确认、必须收尾的一次性操作可独立结束。不要把这种例外用于周期任务。

## 可选的独立设置

让模块实现 `ConfigurableModule`。底座自动显示调节按钮，提供标题、完成和恢复默认设置。模块自行实现设置内容和重置逻辑，使用 [ModuleSettingsStore](../Sources/NotchBase/Modules/ModuleSettings.swift) 保存每个模块的偏好。以下为可放进 `ObservableObject` 模块的片段。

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

实现 `makeSettingsView() -> AnyView` 返回设置视图，视图通过 `@ObservedObject` 观察模块，控件可绑定 `$model.options.showsLabel`。配置缺失或无法解码时回退到初始值。更新结构时注意旧值兼容性。设置视图可在模块停用时打开，勿在创建视图时启动服务。

## 内容变化与动效

岛负责开合、卡片高度变化、重排、翻页和拖放提示。模块只需提供自然尺寸。要让局部状态变化更平滑，可对具体控件使用 `.animateChange(.feedback, for: selected)`、`.animateChange(.layout, for: visibleItems)` 或 `.animateChange(.sample, for: value)`。动画曲线、持续时间和辅助功能策略都在底座里。为列表保留稳定标识，让输入、拖动和计时逻辑独立于过渡完成的时间。

## 文件拖入与拖出

接收文件的模块实现 `FileDropReceiving`。入口为 `func receiveFiles(_ urls: [URL]) -> Bool`，成功返回 `true`。接收时模块可能尚未显示。按用户的模块顺序优先选择当前页已启用的接收者，若当前页没有则选其他页的首个接收者。投放只交给所提示的目标，禁用后不转发给其他模块。

底座统一处理接收区、拖动期间的收起保护和成功后的页面定位。用 [FileDragHandle](../Sources/NotchBase/UI/FileDragHandle.swift) 覆盖可拖出区域，传入 URL、完成回调及失效文件回调。只有接收方返回复制成功，才按模块偏好清理对应引用。取消或失败时保留条目。面板注入 `PanelSession`，单独预览拖出控件时也要提供该环境对象。

模块自行决定是否保留引用，底座不会移动、移除原件或写入文件历史。测试接收回调用 `./scripts/test_file_drop.sh`，另需在访达实测跨窗口命中、取消、批量导出、原件移位与禁用后行为。

## 布局边界

- 展开面板宽 380 pt，卡片左右各留 13 pt。建议单张卡片的主体高度控制在 200 pt 内。内容过高由面板统一纵向滚动。提供明确的理想高度，避免直接用无尺寸的 `GeometryReader` 占满主轴。
- 面板使用深色外观。状态变化需要文字、图标或勾选等提示，给纯图标按钮加 `accessibilityLabel`。输入内容过长时设置截断和悬停提示。
- 每侧紧凑指示占 16 × 16 pt。自动模式按用户排序取本侧首个可用指示。手动指定模块时允许借用另一侧的指示。若另一侧已经手动指定同一模块，自动模式会跳过它。模块关闭后回退到默认标记，再启用可恢复选择。
- 面板不获取键盘焦点。需要输入文字时先设计独立编辑窗口或可撤销的焦点切换方案。横向手势用于翻页，卡片内部优先用按钮。
- 若要兼容纯 Command Line Tools 构建，避免依赖只有完整 Xcode 才有的 SwiftUI 宏插件。

## 提交前检查

1. 执行 `./scripts/test.sh` 和 `./scripts/build_app.sh --local`，涉及投放或窗口行为时补做[窗口与拖放测试](RELEASING.md)。对接系统接口时通过协议注入模拟服务，测试中隔离 `UserDefaults` 与通知中心。
2. 在设置里移动、换页、禁用再启用，确认重开后保留选择。检查空页、长内容及左右指示互换。
3. 从紧凑态展开、翻页、固定再收起，确认没有重复计时器或遗留监听。用 `--verbose` 查看启停日志，避免打印个人输入内容。
4. 涉及系统修改的操作提供动作说明、确认、失败提示和必要的恢复路径。
