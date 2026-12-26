import Foundation
import SwiftUI
#if canImport(NotchBaseSDK)
import NotchBaseSDK
#endif

/// CPU 与内存监控。
///
/// `panelVisibilityDidChange` 控制采样。卡片和紧凑指示都隐藏时，采样任务停止。
///
/// - CPU：`host_processor_info` 的每核 tick 差值，占用 = (user + system + nice) / 全部 tick。
/// - 内存：`host_statistics64` 的页计数，已用 = 匿名页 + 联动页 + 压缩页，
///   口径接近“活动监视器 › 内存 › 已用内存”。
@MainActor
final class SystemMonitorModule: ConfigurableModule, AdaptiveCardModule, ModuleActionProviding, ObservableObject {
    let id = "system-monitor"
    let title = "CPU 与内存"
    let icon = "cpu"
    let summary = "查看各核心负载与内存构成"

    struct Options: Codable, Equatable {
        enum Indicator: String, Codable, CaseIterable {
            case automatic = "自动", cpu = "仅 CPU", memory = "仅内存", bars = "双柱图"
        }
        enum Interval: Int, Codable, CaseIterable {
            case fast = 500, normal = 1000, relaxed = 2000, slow = 5000
        }
        var interval = Interval.normal
        var indicator: Indicator?
        var showsCores = true
        var showsMemoryBreakdown = true
    }

    private let store: ModuleSettingsStore<Options>
    @Published var options: Options {
        didSet {
            store.save(options)
            if options.interval != oldValue.interval, samplingTask != nil {
                stopSampling()
                startSampling()
            }
        }
    }

    init(defaults: UserDefaults = .standard) {
        let store = ModuleSettingsStore(id, initial: Options(), defaults: defaults)
        self.store = store
        self.options = store.load()
    }

    func makeSettingsView() -> AnyView { AnyView(SystemMonitorSettings(model: self)) }
    func restoreDefaults() { options = store.initial }

    var moduleActions: [ModuleAction] {
        [ModuleAction(id: "toggle-cores",
                      title: options.showsCores ? "只显示 CPU 总占用率" : "显示各核心负载",
                      icon: "chart.bar") { [weak self] in self?.options.showsCores.toggle() }]
    }

    @Published private(set) var sample = SystemSample()
    let memoryTotal = ProcessInfo.processInfo.physicalMemory
    private var samplingTask: Task<Void, Never>?
    var isSampling: Bool { samplingTask != nil }
    var cpuUsage: Double { sample.cpu?.total ?? 0 }
    var cpuLabel: String { sample.cpu?.total.formatted(.percent.precision(.fractionLength(0))) ?? "—" }
    var coreUsage: [Double] { sample.cpu?.cores ?? [] }
    var memoryUsed: UInt64 { sample.memory?.used ?? 0 }
    var memoryFraction: Double {
        memoryTotal > 0 ? min(1, Double(memoryUsed) / Double(memoryTotal)) : 0
    }

    var memoryLabel: String {
        sample.memory == nil ? "—" : memoryFraction.formatted(.percent.precision(.fractionLength(0)))
    }

    deinit { samplingTask?.cancel() }

    func makeExpandedView() -> AnyView {
        AnyView(SystemMonitorView(model: self))
    }

    var indicatorWidth: CGFloat {
        switch options.indicator ?? .automatic {
        case .automatic: 96
        case .cpu, .memory: 54
        case .bars: 22
        }
    }

    func makeCompactLeadingView() -> AnyView? {
        AnyView(CompactMeter(model: self))
    }

    func panelVisibilityDidChange(isVisible: Bool) {
        if isVisible { startSampling() } else { stopSampling() }
    }

    func activationDidChange(isActive: Bool) {
        if !isActive { stopSampling() }
    }

    private func startSampling() {
        guard !isSampling else { return }
        Log.debug("system monitor sampling started")
        let interval = options.interval.rawValue
        samplingTask = Task.detached(priority: .utility) { [weak self] in
            var sampler = SystemSampler()
            var first = true
            while !Task.isCancelled {
                let snapshot = sampler.read()
                guard await self?.publish(snapshot) == true else { return }
                // 第一轮只有基线，尽早取到第二个读数。后续唤醒允许系统合并。
                do {
                    try await Task.sleep(for: .milliseconds(first ? 250 : interval),
                                         tolerance: .milliseconds(first ? 10 : min(100, interval / 10)))
                } catch { return }
                first = false
            }
        }
    }

    /// 任务在主线程等待期间可能已被取消。一次只通知观察者一个一致的读数。
    private func publish(_ snapshot: SystemSample) -> Bool {
        guard !Task.isCancelled else { return false }
        if sample != snapshot { sample = snapshot }
        return true
    }

    private func stopSampling() {
        guard isSampling else { return }
        samplingTask?.cancel()
        samplingTask = nil
        Log.debug("system monitor sampling stopped")
    }
}

private struct SystemMonitorSettings: View {
    @ObservedObject var model: SystemMonitorModule

    var body: some View {
        PreferenceGroup("监控与显示") {
            PreferenceRow {
                Text("刷新间隔")
                Spacer()
                Picker("刷新间隔", selection: $model.options.interval) {
                    ForEach(SystemMonitorModule.Options.Interval.allCases, id: \.self) { interval in
                        Text("\(Double(interval.rawValue) / 1000, specifier: "%g") 秒").tag(interval)
                    }
                }
                .labelsHidden().frame(width: 108)
            }
            Divider()
            PreferenceRow {
                Text("紧凑提示")
                Spacer()
                Picker("紧凑提示", selection: Binding(
                    get: { model.options.indicator ?? .automatic },
                    set: { model.options.indicator = $0 == .automatic ? nil : $0 }
                )) {
                    ForEach(SystemMonitorModule.Options.Indicator.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .labelsHidden().frame(width: 108)
            }
            Divider()
            PreferenceRow {
                PreferenceToggle("显示各核心负载", isOn: $model.options.showsCores)
            }
            Divider()
            PreferenceRow {
                PreferenceToggle("显示内存构成", isOn: $model.options.showsMemoryBreakdown)
            }
        }
        Text("面板和紧凑提示都未显示此模块时，暂停采样。")
            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - 展开态

private struct SystemMonitorView: View {
    @ObservedObject var model: SystemMonitorModule

    private static func gb(_ bytes: UInt64) -> String {
        String(format: "%.1f", Double(bytes) / 1_073_741_824)
    }

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 12) {
                metric("CPU", value: model.cpuLabel)
                if model.options.showsCores {
                    coreBars
                } else {
                    ProgressView(value: min(1, model.cpuUsage))
                        .tint(.mint).accessibilityHidden(true)
                        .animateChange(.sample, for: model.cpuUsage)
                }
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    metric("内存", value: model.memoryLabel)
                    memoryBar.frame(minWidth: 68)
                    capacity
                }
                VStack(spacing: 5) {
                    HStack {
                        metric("内存", value: model.memoryLabel)
                        Spacer(minLength: 0)
                        capacity
                    }
                    memoryBar
                }
            }
            .accessibilityElement(children: .combine)
            if model.options.showsMemoryBreakdown {
                HStack {
                    legend("应用", model.sample.memory?.app, .mint)
                    Spacer(minLength: 4)
                    legend("联动", model.sample.memory?.wired, .cyan)
                    Spacer(minLength: 4)
                    legend("压缩", model.sample.memory?.compressed, .indigo)
                }
                .lineLimit(1).minimumScaleFactor(0.9)
            }
        }
        .animateChange(.layout, for: model.options.showsCores)
        .animateChange(.layout, for: model.options.showsMemoryBreakdown)
    }

    private var used: String { model.sample.memory.map { Self.gb($0.used) } ?? "—" }

    private var capacity: some View {
        Text(used + " / " + Self.gb(model.memoryTotal) + " GB")
            .font(.system(size: 12, weight: .medium, design: .rounded))
            .monospacedDigit().foregroundStyle(.white.opacity(0.8)).fixedSize()
    }

    private func metric(_ title: String, value: String) -> some View {
        HStack(spacing: 4) {
            Text(title).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
            Spacer(minLength: 0)
            Text(value)
                .font(.system(size: 18, weight: .semibold, design: .rounded))
                .monospacedDigit().contentTransition(.opacity)
                .animateChange(.sample, for: value)
        }
        .frame(width: 90)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title + " 占用")
        .accessibilityValue(value == "—" ? "正在采样" : value)
    }

    private var memoryBar: some View {
        GeometryReader { proxy in
            let scale = proxy.size.width / CGFloat(max(1, model.memoryTotal, model.memoryUsed))
            HStack(spacing: 0) {
                if model.options.showsMemoryBreakdown, let memory = model.sample.memory {
                    Color.mint.frame(width: scale * CGFloat(memory.app))
                    Color.cyan.frame(width: scale * CGFloat(memory.wired))
                    Color.indigo.frame(width: scale * CGFloat(memory.compressed))
                } else {
                    Color.mint.frame(width: scale * CGFloat(model.memoryUsed))
                }
                Spacer(minLength: 0)
            }
        }
        .frame(height: 7)
        .animateChange(.sample, for: model.sample.memory)
        .background(.white.opacity(0.1))
        .clipShape(Capsule())
        .accessibilityHidden(true)
    }

    private func legend(_ label: String, _ bytes: UInt64?, _ color: Color) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(label + " " + (bytes.map { Self.gb($0) + " GB" } ?? "—")).monospacedDigit().foregroundStyle(.white.opacity(0.74))
        }
        .font(.system(size: 11))
    }

    private var coreBars: some View {
        let values = model.coreUsage.isEmpty
            ? Array(repeating: 0.0, count: ProcessInfo.processInfo.activeProcessorCount)
            : model.coreUsage
        return HStack(alignment: .bottom, spacing: min(4, 108 / CGFloat(max(values.count, 1)))) {
            ForEach(Array(values.enumerated()), id: \.offset) { i, value in
                ZStack(alignment: .bottom) {
                    RoundedRectangle(cornerRadius: 3).fill(.white.opacity(0.085))
                    RoundedRectangle(cornerRadius: 3)
                        .fill(value > 0.85 ? Color.orange : Color.mint)
                        .frame(height: model.sample.cpu == nil ? 0 : max(1, 24 * value))
                }
                .accessibilityElement()
                .accessibilityLabel("核心 \(i + 1)")
                .accessibilityValue(model.sample.cpu == nil ? "正在采样" : value.formatted(.percent.precision(.fractionLength(0))))
            }
        }
        .frame(height: 24)
        .animateChange(.sample, for: model.coreUsage)
    }
}

// MARK: - 紧凑态

private struct CompactMeter: View {
    @ObservedObject var model: SystemMonitorModule

    var body: some View {
        let mode = model.options.indicator ?? .automatic
        ViewThatFits(in: .horizontal) {
            if mode != .bars {
                HStack(spacing: 6) {
                    if mode != .memory { reading("cpu", model.cpuLabel, model.cpuUsage, .mint) }
                    if mode != .cpu { reading("memorychip", model.memoryLabel, model.memoryFraction, .cyan) }
                }
                .fixedSize()
            }
            HStack(alignment: .bottom, spacing: 3) {
                bar(model.cpuUsage, .mint)
                bar(model.memoryFraction, .cyan)
            }
        }
        .help("CPU \(model.cpuLabel) · 内存 \(model.memoryLabel)")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("CPU 与内存")
        .accessibilityValue("CPU \(model.cpuLabel)，内存 \(model.memoryLabel)")
    }

    private func reading(_ icon: String, _ label: String, _ fraction: Double, _ color: Color) -> some View {
        HStack(spacing: 3) {
            Image(systemName: icon).font(.system(size: 11, weight: .medium))
                .frame(width: 13).foregroundStyle(fraction > 0.85 ? .orange : color)
            Text(label).font(.system(size: 11, weight: .semibold, design: .rounded))
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
                .frame(width: 29, alignment: .trailing).foregroundStyle(.white)
        }
    }

    private func bar(_ fraction: Double, _ color: Color) -> some View {
        ZStack(alignment: .bottom) {
            Capsule().fill(.white.opacity(0.25))
            Capsule()
                .fill(fraction > 0.85 ? .orange : color)
                .frame(height: max(1.5, 14 * min(max(fraction, 0), 1)))
        }
        .frame(width: 5, height: 14)
        .animateChange(.sample, for: fraction)
    }
}
