import NotchBaseSDK
import SwiftUI

@MainActor
final class HydrationModule: ConfigurableModule, ModuleActionProviding, ObservableObject {
    let id = "org.example.hydration"
    let title = "喝水计数"
    let summary = "记录喝水杯数，重启后继续"
    let icon = "drop.fill"

    // 练习升级时改为 true，再把 module.json 中的版本改为 1.1.0。
    private let supportsUndo = false
    private let settings: ModuleSettingsStore<Int>
    private var countKey: String { "modules.data." + id + ".cups" }
    @Published private(set) var count = 0
    @Published private(set) var canUndo = false
    @Published var goal: Int {
        didSet { if goal != oldValue { settings.save(goal) } }
    }

    init() {
        settings = ModuleSettingsStore(id, initial: 8, defaults: .standard)
        let stored = settings.load()
        goal = [4, 8, 12].contains(stored) ? stored : settings.initial
        count = max(0, UserDefaults.standard.integer(forKey: countKey))
    }

    func add() {
        guard count < Int.max else { return }
        count += 1
        canUndo = supportsUndo
        UserDefaults.standard.set(count, forKey: countKey)
    }

    func undo() {
        guard canUndo, count > 0 else { return }
        count -= 1
        canUndo = false
        UserDefaults.standard.set(count, forKey: countKey)
    }

    func activationDidChange(isActive: Bool) {
        if !isActive { canUndo = false }
    }

    func makeExpandedView() -> AnyView { AnyView(HydrationView(model: self)) }
    func makeCompactLeadingView() -> AnyView? { AnyView(HydrationView(model: self, compact: true)) }
    func makeSettingsView() -> AnyView { AnyView(GoalView(model: self)) }
    func restoreDefaults() { goal = settings.initial }

    var moduleActions: [ModuleAction] {
        var actions = [ModuleAction(id: "add", title: "喝水 +1（当前 \(count) 杯）", icon: icon) { [weak self] in
            self?.add()
        }]
        if canUndo {
            actions.append(ModuleAction(id: "undo", title: "撤销上一杯", icon: "arrow.uturn.backward") { [weak self] in
                self?.undo()
            })
        }
        return actions
    }
}

private struct HydrationView: View {
    @ObservedObject var model: HydrationModule
    var compact = false

    var body: some View {
        if compact {
            Text(model.count > 99 ? "99+" : "\(model.count)")
                .font(.system(size: 11, weight: .semibold)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.65).frame(width: 16)
                .accessibilityLabel("已喝 \(model.count) 杯")
        } else {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 6) {
                    ModuleUI.metric("\(model.count) / \(model.goal) 杯", label: "喝水计数")
                    ModuleUI.progress(Double(model.count) / Double(model.goal), label: "目标进度")
                }
                if model.canUndo { ModuleUI.actionButton("撤销上一杯") { model.undo() } }
                ModuleUI.actionButton("+1 杯", primary: true) { model.add() }
            }
        }
    }
}

private struct GoalView: View {
    @ObservedObject var model: HydrationModule
    var body: some View {
        Picker("目标杯数", selection: $model.goal) {
            ForEach([4, 8, 12], id: \.self) { Text("\($0) 杯") }
        }
        .pickerStyle(.segmented)
    }
}
