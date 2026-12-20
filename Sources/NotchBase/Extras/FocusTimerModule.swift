import Foundation
import SwiftUI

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
final class FocusTimerModule: ModuleWithTemporaryWork, ConfigurableModule, ModuleActionProviding, HostedModule, ObservableObject {
    let id = "focus-timer"
    let title = "专注计时"
    let icon = "timer"
    let summary = "安排一段专注或休息时间，到点在面板提示"
    let isEnabledByDefault = false
    var disableWarning: String? {
        state == .running || state == .paused ? "当前的\(phase.rawValue)计时将被取消。" : nil
    }
    var quitWarning: String? { disableWarning }

    struct Options: Codable, Equatable {
        var focusMinutes = 25
        var restMinutes = 5

        var validated: Self {
            Self(focusMinutes: min(120, max(1, focusMinutes)), restMinutes: min(60, max(1, restMinutes)))
        }
    }

    enum Phase: String { case focus = "专注", rest = "休息" }
    enum State { case ready, running, paused, finished }
    private let store: ModuleSettingsStore<Options>
    private let clock: any FocusTimerClock
    private weak var host: (any ModuleHost)?
    private var active = false
    private var visible = false
    private var wakeID: UUID?
    private var deadline: Duration = .zero
    private var pausedRemaining: Duration = .zero
    private var length = 0
    @Published private var displaySeconds = 0
    @Published private(set) var phase: Phase = .focus
    @Published private(set) var state: State = .ready
    @Published var options: Options { didSet { store.save(options.validated) } }

    init(defaults: UserDefaults = .standard, clock: (any FocusTimerClock)? = nil) {
        self.clock = clock ?? ContinuousTimerClock()
        let store = ModuleSettingsStore(id, initial: Options(), defaults: defaults)
        self.store = store
        options = store.load().validated
    }

    func connect(to host: any ModuleHost) { self.host = host }
    func makeExpandedView() -> AnyView { AnyView(FocusTimerCard(model: self)) }
    func makeCompactTrailingView() -> AnyView? { AnyView(FocusTimerRing(model: self, compact: true)) }
    func makeSettingsView() -> AnyView { AnyView(FocusTimerSettings(model: self)) }
    func restoreDefaults() { options = store.initial }

    func activationDidChange(isActive: Bool) {
        active = isActive
        if !active {
            visible = false
            reset()
        }
    }

    func panelVisibilityDidChange(isVisible: Bool) {
        guard active, visible != isVisible else { return }
        visible = isVisible
        if state == .running { update() }
    }

    var secondsLeft: Int { state == .ready ? options.validated.focusMinutes * 60 : displaySeconds }
    var timeLabel: String { String(format: "%02d:%02d", secondsLeft / 60, secondsLeft % 60) }
    var durationLabel: String { state == .finished ? "\(length / 60) 分钟" : timeLabel }
    var nextLabel: String {
        phase == .focus ? "休息 \(options.validated.restMinutes) 分钟" : "专注 \(options.validated.focusMinutes) 分钟"
    }
    var progress: Double { length > 0 ? 1 - Double(secondsLeft) / Double(length) : 0 }
    var tint: Color { phase == .focus ? .mint : .cyan }
    var status: String {
        switch state {
        case .ready: "准备专注"
        case .running: phase.rawValue + "中"
        case .paused: phase.rawValue + "已暂停"
        case .finished: phase.rawValue + "完成"
        }
    }

    func start(_ phase: Phase) {
        guard active, state == .ready || state == .finished else { return }
        self.phase = phase
        let minutes = phase == .focus ? options.validated.focusMinutes : options.validated.restMinutes
        length = minutes * 60
        deadline = clock.now + .seconds(length)
        state = .running
        update()
    }

    func pause() {
        guard active, state == .running else { return }
        let remaining = deadline - clock.now
        guard remaining > .zero else { complete(); return }
        cancelWake()
        // 暂停保留亚秒精度，多次暂停和继续不会逐次多出一秒。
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
        cancelWake()
        phase = .focus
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
        host?.reveal(for: .seconds(4))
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
            return [
                ModuleAction(id: "focus", title: "开始专注 · \(options.validated.focusMinutes) 分钟", icon: "timer") {
                    [weak self] in self?.start(.focus)
                },
                ModuleAction(id: "rest", title: "开始休息 · \(options.validated.restMinutes) 分钟", icon: "cup.and.saucer") {
                    [weak self] in self?.start(.rest)
                }
            ]
        case .running, .paused:
            let action = state == .running
                ? ModuleAction(id: "pause", title: "暂停计时", icon: "pause") { [weak self] in self?.pause() }
                : ModuleAction(id: "resume", title: "继续计时", icon: "play") { [weak self] in self?.resume() }
            if state == .running { return [action] }
            return [action, ModuleAction(id: "reset", title: "重置计时", icon: "arrow.counterclockwise") {
                [weak self] in self?.reset()
            }]
        }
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
        HStack(spacing: 12) {
            FocusTimerRing(model: model, compact: false).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(model.status).font(.system(size: 11, weight: .medium)).foregroundStyle(model.tint)
                Text(model.durationLabel)
                    .font(.system(size: 26, weight: .semibold, design: .rounded)).monospacedDigit()
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 2)
            HStack(spacing: 7) {
                if model.state == .paused || model.state == .finished {
                    IconButton(systemName: "arrow.counterclockwise", accessibilityLabel: "重置计时", action: model.reset)
                }
                switch model.state {
                case .ready:
                    Button { model.start(.rest) } label: {
                        Text(model.nextLabel).frame(minHeight: 28).contentShape(Rectangle())
                    }
                    .buttonStyle(IslandPressStyle()).foregroundStyle(.secondary).font(.system(size: 12))
                    NotchButton(title: "开始专注") { model.start(.focus) }
                case .running:
                    NotchButton(title: "暂停", action: model.pause).help("暂停后可继续或重置")
                case .paused:
                    NotchButton(title: "继续", action: model.resume)
                case .finished:
                    NotchButton(title: model.nextLabel) { model.start(model.phase == .focus ? .rest : .focus) }
                }
            }
        }
        .padding(.horizontal, 4).frame(minHeight: 56)
        .lineLimit(1).minimumScaleFactor(0.85)
        .animateChange(.feedback, for: model.state)
    }
}

private struct FocusTimerSettings: View {
    @ObservedObject var model: FocusTimerModule

    var body: some View {
        PreferenceGroup("每轮时长") {
            PreferenceRow {
                Stepper("专注 \(model.options.focusMinutes) 分钟", value: $model.options.focusMinutes, in: 1...120)
            }
            Divider()
            PreferenceRow {
                Stepper("休息 \(model.options.restMinutes) 分钟", value: $model.options.restMinutes, in: 1...60)
            }
        }
        Text("新时长从下一轮生效。到点后在面板提示，下一轮手动开始。要提前结束，先暂停再重置。")
            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}
