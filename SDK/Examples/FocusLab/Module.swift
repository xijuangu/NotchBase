import NotchBaseSDK
import SwiftUI

// ContinuousClock 包含睡眠时间。卡片隐藏时只等待截止时刻，唤醒时直接计算余额。
@MainActor protocol FocusClock: AnyObject {
    var now: Duration { get }
    func schedule(_ time: Duration, _ fire: @escaping @MainActor () -> Void)
    func cancel()
}

@MainActor private final class SystemClock: FocusClock {
    private let origin = ContinuousClock.now
    private var pending: Task<Void, Never>?
    var now: Duration { origin.duration(to: .now) }
    func schedule(_ time: Duration, _ fire: @escaping @MainActor () -> Void) {
        cancel()
        let deadline = origin.advanced(by: time)
        pending = Task {
            do { try await ContinuousClock().sleep(until: deadline, tolerance: .milliseconds(20)) }
            catch { return }
            if !Task.isCancelled { fire() }
        }
    }
    func cancel() { pending?.cancel(); pending = nil }
    deinit { pending?.cancel() }
}

@MainActor final class FocusLabModule: ConfigurableModule, HostedModule, ModuleActionProviding, ObservableObject {
    let id = "org.example.focus-lab"
    let title = "轻计时"
    let icon = "timer"
    let summary = "选择一段时间，到点提醒"
    static let presets = [15, 60, 300, 900, 1500, 2700]
    enum Phase { case ready, running, paused, done }
    @Published private(set) var phase: Phase = .ready
    @Published private(set) var selected: Int
    @Published private(set) var seconds: Int
    private let settings: ModuleSettingsStore<Int>
    private let clock: any FocusClock
    private weak var host: (any ModuleHost)?
    private var active = false
    private var visible = false
    private var deadline: Duration = .zero
    private var remaining: Duration = .zero
    private var roundSeconds: Int
    private var revision = 0

    init(clock: any FocusClock = SystemClock(), defaults: UserDefaults = .standard) {
        self.clock = clock
        let store = ModuleSettingsStore(id, initial: 1500, defaults: defaults)
        settings = store
        let value = store.load()
        let duration = Self.presets.contains(value) ? value : store.initial
        selected = duration
        roundSeconds = duration
        seconds = duration
    }

    var display: String { String(format: "%02d:%02d", seconds / 60, seconds % 60) }
    var fraction: Double { Double(seconds) / Double(roundSeconds) }

    func connect(to host: any ModuleHost) { self.host = host }
    func activationDidChange(isActive: Bool) {
        active = isActive
        if !active { visible = false; reset() }
    }
    func panelVisibilityDidChange(isVisible: Bool) {
        guard visible != isVisible else { return }
        visible = isVisible
        if active && phase == .running { refresh() }
    }

    func select(_ value: Int) {
        guard Self.presets.contains(value), phase == .ready || phase == .done else { return }
        selected = value
        settings.save(value)
        reset()
    }
    func restoreDefaults() {
        selected = settings.initial
        settings.save(selected)
        if phase == .ready || phase == .done { reset() }
    }

    private func cancel() {
        revision &+= 1
        clock.cancel()
    }
    private func reset() {
        cancel()
        roundSeconds = selected
        seconds = selected
        phase = .ready
    }
    private func start() {
        guard active, phase != .running else { return }
        if phase != .paused { roundSeconds = selected }
        deadline = clock.now + (phase == .paused ? remaining : .seconds(roundSeconds))
        phase = .running
        refresh()
    }
    private func pause() {
        guard active, phase == .running else { return }
        refresh(pausing: true)
    }
    private func refresh(pausing: Bool = false) {
        cancel()
        remaining = max(.zero, deadline - clock.now)
        let parts = remaining.components
        let rounded = Int(parts.seconds) + (parts.attoseconds > 0 ? 1 : 0)
        if rounded != seconds { seconds = rounded }
        guard rounded > 0 else {
            phase = .done
            host?.reveal(for: .seconds(4))
            return
        }
        if pausing { phase = .paused; return }
        let request = revision
        let next = visible ? deadline - .seconds(rounded - 1) : deadline
        clock.schedule(next) { [weak self] in
            guard let self, active, phase == .running, revision == request else { return }
            refresh()
        }
    }

    var moduleActions: [ModuleAction] {
        let main: ModuleAction
        switch phase {
        case .ready, .done:
            main = .init(id: "start", title: phase == .done ? "再来一次" : "开始", icon: "play.fill") { [weak self] in self?.start() }
        case .running:
            main = .init(id: "pause", title: "暂停", icon: "pause.fill") { [weak self] in self?.pause() }
        case .paused:
            main = .init(id: "resume", title: "继续", icon: "play.fill") { [weak self] in self?.start() }
        }
        if phase == .ready { return [main] }
        return [main, .init(id: "reset", title: "重置", icon: "arrow.counterclockwise") { [weak self] in self?.reset() }]
    }

    func makeExpandedView() -> AnyView { AnyView(FocusView(model: self, mode: .card)) }
    func makeCompactTrailingView() -> AnyView? { AnyView(FocusView(model: self, mode: .compact)) }
    func makeSettingsView() -> AnyView { AnyView(FocusView(model: self, mode: .settings)) }
}

private struct FocusView: View {
    enum Mode { case card, compact, settings }
    @ObservedObject var model: FocusLabModule
    let mode: Mode

    private var picker: some View {
        Picker("时长", selection: Binding(get: { model.selected }, set: { model.select($0) })) {
            ForEach(FocusLabModule.presets, id: \.self) { seconds in
                Text(seconds == 15 ? "15 秒" : "\(seconds / 60) 分钟").tag(seconds)
            }
        }
        .fixedSize().disabled(model.phase == .running || model.phase == .paused)
    }

    var body: some View {
        switch mode {
        case .compact:
            if model.phase == .done {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.mint)
            } else {
                ModuleUI.compactRing(model.fraction, label: "还剩 " + model.display)
            }
        case .settings:
            VStack(alignment: .leading, spacing: 8) {
                picker
                Text("记住上次选择的时长。停用或退出应用会结束本轮计时。")
                    .font(.callout).foregroundStyle(.secondary)
            }
        case .card:
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 8) {
                    ModuleUI.metric(model.display, label: "剩余时间")
                    if model.phase == .ready { picker.labelsHidden() }
                    if model.phase == .done { ModuleUI.status("时间到") }
                    Spacer(minLength: 0)
                    ForEach(model.moduleActions.reversed()) { item in
                        ModuleUI.actionButton(item.title, primary: item.id != "reset", action: item.action)
                    }
                }
                ModuleUI.progress(model.fraction, label: "剩余时间")
            }
        }
    }
}
