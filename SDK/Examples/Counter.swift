import NotchBaseSDK
import SwiftUI

/// 在 SDK 目录执行 ./build_plugin.sh --example，随后双击 Counter.notchplugin。
@MainActor
final class CounterModule: ConfigurableModule, ModuleActionProviding, ObservableObject {
    let id = "org.example.counter"
    let title = "随手计数"
    let icon = "plus.circle"
    let summary = "点击计数，在模块设置里调整步长"

    @Published private(set) var count = 0
    @Published var step: Int {
        didSet { if step != oldValue { settings.save(step) } }
    }
    private let settings: ModuleSettingsStore<Int>

    init() {
        settings = ModuleSettingsStore(id, initial: 1, defaults: .standard)
        let stored = settings.load()
        step = [1, 5, 10].contains(stored) ? stored : 1
    }

    func increment() { count += step }
    func reset() { count = 0 }
    func makeExpandedView() -> AnyView { AnyView(CounterView(model: self)) }
    func makeSettingsView() -> AnyView { AnyView(CounterSettings(model: self)) }
    func restoreDefaults() { step = settings.initial }

    var moduleActions: [ModuleAction] {
        var actions = [ModuleAction(id: "increment", title: "随手计数 +\(step)", icon: icon) { [weak self] in
            self?.increment()
        }]
        if count > 0 {
            actions.append(ModuleAction(id: "clear", title: "清零（当前 \(count)）", icon: "arrow.counterclockwise") { [weak self] in
                self?.reset()
            })
        }
        return actions
    }
}

private struct CounterView: View {
    @ObservedObject var model: CounterModule

    var body: some View {
        HStack {
            Text("\(model.count)").font(.title2.weight(.medium)).monospacedDigit()
            Spacer()
            Button("清零") { model.reset() }.disabled(model.count == 0)
            Button("+\(model.step)") { model.increment() }.buttonStyle(.borderedProminent)
        }
    }
}

private struct CounterSettings: View {
    @ObservedObject var model: CounterModule

    var body: some View {
        Picker("每次增加", selection: $model.step) {
            ForEach([1, 5, 10], id: \.self) { Text("\($0)") }
        }
        .pickerStyle(.segmented)
    }
}
