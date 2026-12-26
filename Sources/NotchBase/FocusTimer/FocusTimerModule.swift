import Foundation
import SwiftUI
#if canImport(NotchBaseSDK)
import NotchBaseSDK
#endif

/// 所有时刻均相对同一单调时钟。每个计时器最多保留一个待执行的唤醒。
@MainActor
protocol FocusTimerClock: AnyObject {
    var now: Duration { get }
    func schedule(at instant: Duration, _ action: @escaping @MainActor () -> Void)
    func cancel()
}

@MainActor
private final class ContinuousTimerClock: FocusTimerClock {
    private let origin = ContinuousClock.now
    private var task: Task<Void, Never>?
    var now: Duration { origin.duration(to: .now) }

    func schedule(at instant: Duration, _ action: @escaping @MainActor () -> Void) {
        cancel()
        let wake = origin.advanced(by: instant)
        task = Task { @MainActor in
            do {
                try await ContinuousClock().sleep(until: wake, tolerance: .milliseconds(20))
            } catch { return }
            if !Task.isCancelled { action() }
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
    }

    deinit { task?.cancel() }
}

@MainActor
final class FocusTimerModule: ModuleWithTemporaryWork, ConfigurableModule, AdaptiveCardModule, ModuleActionProviding, CompactNoticeProviding, ObservableObject {
    let id = "dev.notchbase.focus-timer"
    let title = "专注计时"
    let icon = "timer"
    let summary = "设置专注和休息时长，到点提醒"
    let isEnabledByDefault = false
    var disableWarning: String? {
        state == .running || state == .paused ? "将取消本轮\(phase.rawValue)计时。" : nil
    }
    var quitWarning: String? { disableWarning }

    nonisolated static let maximum = 99 * 3600 + 59 * 60 + 59

    struct Options: Codable, Equatable {
        var focusSeconds: Int
        var restSeconds: Int

        var validated: Self {
            Self(focusSeconds: min(maximum, max(1, focusSeconds)),
                 restSeconds: min(maximum, max(1, restSeconds)))
        }

        init(focusSeconds: Int = 25 * 60, restSeconds: Int = 5 * 60) {
            self.focusSeconds = focusSeconds
            self.restSeconds = restSeconds
        }

        // 旧偏好按各自的分钟上限校验后再换算，只在用户更改设置时写回。
        private enum Legacy: CodingKey { case focusMinutes, restMinutes }
        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            let old = try decoder.container(keyedBy: Legacy.self)
            focusSeconds = try values.decodeIfPresent(Int.self, forKey: .focusSeconds)
                ?? min(120, max(1, old.decodeIfPresent(Int.self, forKey: .focusMinutes) ?? 25)) * 60
            restSeconds = try values.decodeIfPresent(Int.self, forKey: .restSeconds)
                ?? min(60, max(1, old.decodeIfPresent(Int.self, forKey: .restMinutes) ?? 5)) * 60
        }
    }

    enum Phase: String, CaseIterable {
        case focus = "专注", rest = "休息"
        var next: Self { self == .focus ? .rest : .focus }
    }
    enum State { case ready, running, paused, finished }
    private let store: ModuleSettingsStore<Options>
    private let clock: any FocusTimerClock
    private weak var host: (any ModuleHost)?
    private var active = false
    private var visible = false
    private var wakeID: UUID?
    private var deadline: Duration = .zero
    private var pausedRemaining: Duration = .zero
    @Published private var length = 0
    /// 专注和休息分别保留下一轮时长，与默认设置分开。
    @Published private var upcoming: [Phase: Int] = [:]
    @Published private var displaySeconds = 0
    @Published private(set) var phase: Phase = .focus
    @Published private(set) var state: State = .ready
    @Published private(set) var wideCard = false
    @Published var options: Options {
        didSet {
            if oldValue.focusSeconds != options.focusSeconds { upcoming[.focus] = nil }
            if oldValue.restSeconds != options.restSeconds { upcoming[.rest] = nil }
            store.save(options.validated)
        }
    }

    init(defaults: UserDefaults = .standard, clock: (any FocusTimerClock)? = nil) {
        self.clock = clock ?? ContinuousTimerClock()
        let store = ModuleSettingsStore("focus-timer", initial: Options(), defaults: defaults)
        self.store = store
        options = store.load().validated
    }

    func connect(to host: any ModuleHost) { self.host = host }
    func makeExpandedView() -> AnyView { AnyView(FocusTimerCard(model: self)) }
    var indicatorWidth: CGFloat { 96 }
    func layoutDidChange(_ allocation: ModuleAllocation) {
        guard allocation.space.surface == .card else { return }
        let wide = allocation.size.width >= 440
        if wideCard != wide { wideCard = wide }
    }

    func makeCompactTrailingView() -> AnyView? { AnyView(FocusTimerIndicator(model: self)) }
    func makeSettingsView() -> AnyView { AnyView(FocusTimerSettings(model: self)) }
    func restoreDefaults() {
        upcoming.removeAll()
        options = store.initial
    }

    func activationDidChange(isActive: Bool) {
        active = isActive
        if !active {
            visible = false
            upcoming.removeAll()
            phase = .focus
            stop()
        }
    }

    func panelVisibilityDidChange(isVisible: Bool) {
        guard active, visible != isVisible else { return }
        visible = isVisible
        if state == .running { update() }
    }

    func defaultSeconds(for phase: Phase) -> Int {
        phase == .focus ? options.validated.focusSeconds : options.validated.restSeconds
    }

    private func seconds(for phase: Phase) -> Int {
        if state == .finished && phase == self.phase { return repeatSeconds }
        return upcoming[phase] ?? defaultSeconds(for: phase)
    }

    // 运行中允许加时，累计时长可能超过一次能设置的最大值。
    private var repeatSeconds: Int { min(length, Self.maximum) }
    var resetLabel: String { "恢复本轮\(phase.rawValue)时长 · \(formatted(repeatSeconds))" }

    private func formatted(_ seconds: Int) -> String {
        String(format: "%02d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
    }

    var secondsLeft: Int { state == .ready ? seconds(for: phase) : displaySeconds }
    var timeLabel: String { formatted(secondsLeft) }
    var durationLabel: String { state == .finished ? formatted(length) : timeLabel }
    var nextLabel: String { "\(phase.next.rawValue) \(formatted(seconds(for: phase.next)))" }
    var canStartNext: Bool { seconds(for: phase.next) > 0 }
    var progress: Double { length > 0 ? 1 - Double(secondsLeft) / Double(length) : 0 }
    var tint: Color { phase == .focus ? .mint : .cyan }
    var status: String {
        switch state {
        case .ready: "准备" + phase.rawValue
        case .running: phase.rawValue + "中"
        case .paused: phase.rawValue + "已暂停"
        case .finished: phase.rawValue + "完成"
        }
    }

    func selectPhase(_ phase: Phase) {
        guard active, state == .ready else { return }
        self.phase = phase
    }

    func prepareNext() {
        guard active, state == .finished else { return }
        phase = phase.next
        length = 0
        state = .ready
    }

    func chooseSeconds(_ seconds: Int, for phase: Phase) {
        guard active, state == .ready, self.phase == phase, (0...Self.maximum).contains(seconds) else { return }
        upcoming[phase] = seconds == defaultSeconds(for: phase) ? nil : seconds
    }

    func adjustSeconds(by delta: Int) {
        guard active, delta != 0, (-Self.maximum...Self.maximum).contains(delta) else { return }
        if state == .ready {
            chooseSeconds(secondsLeft + delta, for: phase)
            return
        }
        guard state == .running || state == .paused else { return }
        // 按实际期限调整，保留已过时间和亚秒。运行或暂停时，剩余时间至少为一秒。
        let remaining = state == .running ? deadline - clock.now : pausedRemaining
        guard remaining > .zero else { complete(); return }
        guard (1...Self.maximum).contains(Self.roundUp(remaining) + delta) else { return }
        length += delta
        if state == .running {
            deadline += .seconds(delta)
            update()
        } else {
            pausedRemaining += .seconds(delta)
            displaySeconds = Self.roundUp(pausedRemaining)
        }
    }

    func start(_ phase: Phase) {
        guard active, state == .ready || state == .finished else { return }
        let duration = seconds(for: phase)
        guard duration > 0 else { return }
        self.phase = phase
        length = duration
        upcoming[phase] = nil
        deadline = clock.now + .seconds(length)
        state = .running
        update()
    }

    func pause() {
        guard active, state == .running else { return }
        let remaining = deadline - clock.now
        guard remaining > .zero else { complete(); return }
        cancelWake()
        // 保留亚秒精度，避免多次暂停和继续时累计取整误差。
        pausedRemaining = remaining
        displaySeconds = Self.roundUp(remaining)
        state = .paused
    }

    func resume() {
        guard active, state == .paused else { return }
        deadline = clock.now + pausedRemaining
        state = .running
        update()
    }

    func reset() {
        guard active, state == .paused || state == .finished else { return }
        let previous = repeatSeconds
        stop()
        chooseSeconds(previous, for: phase)
    }

    private func stop() {
        cancelWake()
        pausedRemaining = .zero
        length = 0
        state = .ready
    }

    private static func roundUp(_ duration: Duration) -> Int {
        let parts = duration.components
        return Int(parts.seconds) + (parts.attoseconds > 0 ? 1 : 0)
    }

    private func cancelWake() {
        wakeID = nil
        clock.cancel()
    }

    private func complete() {
        cancelWake()
        displaySeconds = 0
        state = .finished
        let duration = length.isMultiple(of: 60) ? "\(length / 60) 分钟" : formatted(length)
        (host as? any CompactNoticeHost)?.post(.init(
            left: .init(icon: .timer, text: phase.rawValue + "结束"), right: .init(text: duration)
        ))
    }

    private func update() {
        let remaining = deadline - clock.now
        guard remaining > .zero else { complete(); return }
        let seconds = Self.roundUp(remaining)
        if displaySeconds != seconds { displaySeconds = seconds }
        // 可见时按下一个整秒边界更新。隐藏时只保留到期唤醒，睡眠后按期限重新校准。
        let wake = visible ? deadline - .seconds(seconds - 1) : deadline
        let request = UUID()
        wakeID = request
        clock.schedule(at: wake) { [weak self] in
            guard let self, self.wakeID == request, self.active, self.state == .running else { return }
            self.update()
        }
    }

    var moduleActions: [ModuleAction] {
        guard active else { return [] }
        switch state {
        case .ready, .finished:
            return Phase.allCases.compactMap { phase in
                let value = seconds(for: phase)
                guard value > 0 else { return nil }
                return ModuleAction(id: phase == .focus ? "focus" : "rest",
                                    title: "开始\(phase.rawValue) · \(formatted(value))",
                                    icon: phase == .focus ? "timer" : "cup.and.saucer") {
                    [weak self] in self?.start(phase)
                }
            }
        case .running, .paused:
            let action = state == .running
                ? ModuleAction(id: "pause", title: "暂停计时", icon: "pause") { [weak self] in self?.pause() }
                : ModuleAction(id: "resume", title: "继续计时", icon: "play") { [weak self] in self?.resume() }
            if state == .running { return [action] }
            return [action, ModuleAction(id: "reset", title: resetLabel, icon: "arrow.counterclockwise") {
                [weak self] in self?.reset()
            }]
        }
    }
}

private struct FocusTimerIndicator: View {
    @ObservedObject var model: FocusTimerModule

    var body: some View {
        let time = model.state == .finished ? "完成"
            : model.secondsLeft >= 3600 ? model.timeLabel : String(model.timeLabel.suffix(5))
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) {
                FocusTimerRing(model: model, compact: true)
                if model.secondsLeft < 3600 {
                    Text(model.state == .paused ? "暂停" : model.phase.rawValue)
                        .font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary)
                }
                Text(time)
            }.fixedSize()
            Text(time).fixedSize()
            FocusTimerRing(model: model, compact: true)
        }
        .font(.system(size: 12, weight: .semibold, design: .rounded)).monospacedDigit()
        .foregroundStyle(.white)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(model.status)
        .accessibilityValue(model.durationLabel)
    }
}

private struct FocusTimerRing: View {
    @ObservedObject var model: FocusTimerModule
    let compact: Bool

    private var symbol: String {
        switch model.state {
        case .paused: "pause.fill"
        case .finished: "checkmark"
        default: model.phase == .focus ? "timer" : "cup.and.saucer.fill"
        }
    }

    var body: some View {
        let width: CGFloat = compact ? 1.6 : 3
        let size: CGFloat = compact ? 14 : 42
        ZStack {
            Circle().stroke(model.tint.opacity(0.2), lineWidth: width)
            Circle().trim(from: 0, to: model.progress)
                .stroke(model.tint, style: StrokeStyle(lineWidth: width, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animateChange(.sample, for: model.progress)
            Image(systemName: symbol).font(.system(size: compact ? 8 : 16, weight: .semibold))
                .foregroundStyle(model.tint)
        }
        .frame(width: size, height: size)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(model.status)
        .accessibilityValue(model.durationLabel)
    }
}

private struct FocusTimerCard: View {
    @ObservedObject var model: FocusTimerModule

    var body: some View {
        let digits = TimerDigits(seconds: model.secondsLeft, minimum: model.state == .ready ? 0 : 1,
                                 running: model.state == .running, wide: model.wideCard,
                                 tint: model.tint, adjust: model.adjustSeconds)
        ViewThatFits(in: .horizontal) {
            if model.state == .finished {
                completion
            } else {
                HStack(spacing: 0) {
                    indicator.frame(width: 88, alignment: .leading)
                    Spacer(minLength: 4)
                    digits
                    Spacer(minLength: 4)
                    actions.frame(width: 83, alignment: .trailing)
                }
                VStack(spacing: 6) {
                    digits
                    HStack { indicator; Spacer(); actions }
                }
            }
        }
        .padding(.horizontal, 2).frame(minHeight: 66)
        .lineLimit(1).minimumScaleFactor(0.85)
        .animateChange(.feedback, for: model.state)
    }

    @ViewBuilder private var indicator: some View {
        if model.state == .ready {
            phases
        } else {
            HStack(spacing: 7) {
                FocusTimerRing(model: model, compact: false).accessibilityHidden(true)
                Text(model.state == .paused ? model.phase.rawValue : model.status)
                    .font(.system(size: 12, weight: .medium)).foregroundStyle(model.tint)
                    .accessibilityLabel(model.status)
            }
        }
    }

    private var phases: some View {
        HStack(spacing: 0) {
            ForEach(FocusTimerModule.Phase.allCases, id: \.self) { phase in
                let selected = model.phase == phase
                Button { model.selectPhase(phase) } label: {
                    Text(phase.rawValue)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(selected ? model.tint : .white.opacity(0.65))
                        .frame(width: 41, height: 26)
                        .background(Capsule().fill(selected ? model.tint.opacity(0.16) : .clear))
                        .contentShape(Capsule())
                }
                .buttonStyle(IslandPressStyle())
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(2).background(.white.opacity(0.06), in: Capsule())
        .animateChange(.feedback, for: model.phase)
    }

    @ViewBuilder private var actions: some View {
        switch model.state {
        case .ready:
            HStack(spacing: 6) {
                let standard = model.defaultSeconds(for: model.phase)
                if model.secondsLeft != standard {
                    IconButton(systemName: "arrow.uturn.backward", accessibilityLabel: "恢复当前模式的默认时长") {
                        model.chooseSeconds(standard, for: model.phase)
                    }.help("恢复当前模式的默认时长")
                }
                NotchButton(title: "开始") { model.start(model.phase) }
                    .disabled(model.secondsLeft == 0)
                    .opacity(model.secondsLeft == 0 ? 0.45 : 1)
                    .accessibilityLabel("开始" + model.phase.rawValue)
            }
        case .running:
            NotchButton(title: "暂停", action: model.pause).help("暂停后可继续或重置")
        case .paused:
            HStack(spacing: 7) {
                IconButton(systemName: "arrow.counterclockwise", accessibilityLabel: model.resetLabel, action: model.reset).help(model.resetLabel)
                NotchButton(title: "继续", action: model.resume)
            }
        case .finished: EmptyView()
        }
    }

    private var completion: some View {
        HStack(spacing: 8) {
            FocusTimerRing(model: model, compact: false).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(model.status).font(.system(size: 11, weight: .medium)).foregroundStyle(model.tint)
                Text(model.durationLabel)
                    .font(.system(size: 22, weight: .semibold, design: .rounded)).monospacedDigit()
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 2)
            IconButton(systemName: "arrow.counterclockwise", accessibilityLabel: model.resetLabel, action: model.reset).help(model.resetLabel)
            IconButton(systemName: "pencil", accessibilityLabel: "设置下一轮时长", action: model.prepareNext)
            if model.canStartNext {
                NotchButton(title: model.nextLabel) { model.start(model.phase.next) }
            }
        }
    }
}

/// 卡片和模块设置共用时、分、秒控件。点按或长按箭头即可调整时长。
private struct TimerDigits: View {
    let seconds: Int
    let minimum: Int
    var running = false
    var wide = false
    private var fieldWidth: CGFloat { wide ? 56 : 44 }
    private var digitHeight: CGFloat { wide ? 38 : 30 }
    private var digitFont: Font { .system(size: wide ? 31 : 25, weight: .semibold, design: .rounded) }
    let tint: Color
    let adjust: (Int) -> Void
    @State private var hovered: Int?

    var body: some View {
        HStack(spacing: 0) {
            field("小时", step: 3600)
            Text(":").foregroundStyle(.secondary)
            field("分钟", step: 60)
            Text(":").foregroundStyle(.secondary)
            field("秒", step: 1)
        }
        .font(digitFont).monospacedDigit()
        .fixedSize()
    }

    private func field(_ unit: String, step: Int) -> some View {
        let value = step == 3600 ? seconds / step : seconds / step % 60
        let digits = Text(String(format: "%02d", value))
            .font(digitFont).monospacedDigit()
        let focused = hovered == step
        return VStack(spacing: 0) {
            arrow("up", unit: unit, by: step)
            if running {
                digits.frame(height: digitHeight)
            } else {
                Menu {
                    let choices = step == 3600 ? [0, 1, 2, 3, 4, 6, 8, 12, 24, 48, 72, 99]
                                               : [0, 1, 3, 5, 10, 15, 20, 25, 30, 35, 40, 45, 50, 55, 59]
                    ForEach(choices, id: \.self) { target in
                        let delta = (target - value) * step
                        Button("\(target) \(unit)") { adjust(delta) }
                            .disabled(seconds + delta < minimum)
                    }
                } label: { digits }
                .menuStyle(.borderlessButton).menuIndicator(.hidden)
                .frame(width: fieldWidth, height: digitHeight)
                .help("选择\(unit)，点击或长按箭头微调")
            }
            arrow("down", unit: unit, by: -step)
        }
        .frame(width: fieldWidth)
        .foregroundStyle(focused ? tint : .primary)
        .background(focused ? tint.opacity(0.09) : .clear, in: RoundedRectangle(cornerRadius: 10))
        .onHover { inside in hovered = inside ? step : (focused ? nil : hovered) }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(unit)
        .accessibilityValue("\(value) \(unit)")
        .accessibilityAdjustableAction { adjust($0 == .increment ? step : -step) }
    }

    private func arrow(_ direction: String, unit: String, by delta: Int) -> some View {
        let enabled = (minimum...FocusTimerModule.maximum).contains(seconds + delta)
        return Button { adjust(delta) } label: {
            Image(systemName: "chevron." + direction)
                .font(.system(size: 10, weight: .semibold))
                .frame(width: fieldWidth, height: wide ? 21 : 18)
                .contentShape(Rectangle())
        }
        .buttonStyle(IslandPressStyle()).buttonRepeatBehavior(.enabled)
        .disabled(!enabled).opacity(enabled ? (running && hovered == nil ? 0.25 : 0.65) : 0.28)
        .accessibilityLabel((delta > 0 ? "增加" : "减少") + " 1 " + unit)
    }
}

private struct FocusTimerSettings: View {
    @ObservedObject var model: FocusTimerModule

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            PreferenceGroup("默认时长") {
                row(.focus, seconds: $model.options.focusSeconds)
                Divider()
                row(.rest, seconds: $model.options.restSeconds)
            }
            Text("默认时长从下一轮生效。临时调整时，点击或长按面板上的箭头。")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func row(_ phase: FocusTimerModule.Phase, seconds: Binding<Int>) -> some View {
        PreferenceRow {
            Text(phase.rawValue)
            Spacer()
            TimerDigits(seconds: seconds.wrappedValue, minimum: 1, tint: .accentColor) { delta in
                let next = seconds.wrappedValue + delta
                if (1...FocusTimerModule.maximum).contains(next) { seconds.wrappedValue = next }
            }
        }
    }
}
