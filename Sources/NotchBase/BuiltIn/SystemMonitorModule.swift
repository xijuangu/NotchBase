import Foundation
import SwiftUI

/// CPU 与内存监控。
///
/// 采样只在面板可见时进行（`panelVisibilityDidChange`），面板收起后没有后台活动。
///
/// - CPU：`host_processor_info` 的每核 tick 差值，占用 = (user + system + nice) / 全部 tick。
/// - 内存：`host_statistics64` 的页计数，已用 = 匿名页 + 联动页 + 压缩页，
///   口径接近“活动监视器 › 内存 › 已用内存”。
@MainActor
final class SystemMonitorModule: ConfigurableModule, ModuleActionProviding, ObservableObject {
    let id = "system-monitor"
    let title = "CPU 与内存"
    let icon = "cpu"
    let summary = "查看各核心负载和内存构成"

    struct Options: Codable, Equatable {
        enum Interval: Int, Codable, CaseIterable {
            case fast = 500, normal = 1000, relaxed = 2000, slow = 5000
        }
        var interval = Interval.normal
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
                      title: options.showsCores ? "仅显示 CPU 总占用" : "分开显示每个 CPU 核心",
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

    deinit { samplingTask?.cancel() }

    func makeExpandedView() -> AnyView {
        AnyView(SystemMonitorView(model: self))
    }

    /// 紧凑态左侧的指示：两根小柱子，左边是 CPU，右边是内存。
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
                PreferenceToggle("分开显示每个 CPU 核心", isOn: $model.options.showsCores)
            }
            Divider()
            PreferenceRow {
                PreferenceToggle("显示内存构成", isOn: $model.options.showsMemoryBreakdown)
            }
        }
        Text("只有此模块可见时才会采样。较长的间隔可减少刷新次数。")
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
        VStack(spacing: 11) {
            HStack(alignment: .center, spacing: 14) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("CPU").font(.caption).foregroundStyle(.secondary)
                    Text(model.cpuLabel)
                        .font(.system(size: 24, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .contentTransition(.opacity)
                        .animateChange(.sample, for: (model.cpuUsage * 100).rounded())
                }
                .frame(width: 84, alignment: .leading)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("CPU 总占用")
                .accessibilityValue(model.sample.cpu == nil ? "等待读数" : model.cpuLabel)
                if model.options.showsCores {
                    coreBars
                } else {
                    ProgressView(value: min(1, model.cpuUsage))
                        .tint(.mint).accessibilityHidden(true)
                        .animateChange(.sample, for: model.cpuUsage)
                }
            }
            Divider()
            VStack(alignment: .leading, spacing: 7) {
                HStack(alignment: .firstTextBaseline) {
                    Text("已用内存").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Text(memoryLabel + " / " + Self.gb(model.memoryTotal) + " GB")
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .contentTransition(.opacity)
                        .animateChange(.sample, for: memoryLabel)
                }
                GeometryReader { proxy in
                    let scale = proxy.size.width / CGFloat(max(1, model.memoryTotal, model.memoryUsed))
                    HStack(spacing: 0) {
                        if model.options.showsMemoryBreakdown, let memory = model.sample.memory {
                            Color.mint.frame(width: scale * CGFloat(memory.app))
                            Color.cyan.frame(width: scale * CGFloat(memory.wired))
                            Color.indigo.frame(width: scale * CGFloat(memory.compressed))
                        } else {
                            Color.mint.frame(width: min(proxy.size.width, scale * CGFloat(model.memoryUsed)))
                        }
                        Spacer(minLength: 0)
                    }
                }
                .frame(height: 7)
                .animateChange(.sample, for: model.sample.memory)
                .background(.white.opacity(0.1))
                .clipShape(Capsule())
                .accessibilityHidden(true)
                if model.options.showsMemoryBreakdown {
                    HStack {
                        legend("应用", model.sample.memory?.app, .mint)
                        Spacer()
                        legend("联动", model.sample.memory?.wired, .cyan)
                        Spacer()
                        legend("压缩", model.sample.memory?.compressed, .indigo)
                    }
                }
            }
        }
        .animateChange(.layout, for: model.options.showsCores)
        .animateChange(.layout, for: model.options.showsMemoryBreakdown)
    }

    private var memoryLabel: String { model.sample.memory.map { Self.gb($0.used) } ?? "—" }

    private func legend(_ label: String, _ bytes: UInt64?, _ color: Color) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(label + " " + (bytes.map { Self.gb($0) + " GB" } ?? "—")).monospacedDigit().foregroundStyle(.white.opacity(0.66))
        }
        .font(.system(size: 10))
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
                        .frame(height: max(2, 36 * min(max(value, 0), 1)))
                }
                .accessibilityElement()
                .accessibilityLabel("核心 \(i + 1)")
                .accessibilityValue(model.sample.cpu == nil ? "等待读数" : value.formatted(.percent.precision(.fractionLength(0))))
            }
        }
        .frame(height: 36)
        .animateChange(.sample, for: model.coreUsage)
    }
}

// MARK: - 紧凑态

private struct CompactMeter: View {
    @ObservedObject var model: SystemMonitorModule

    var body: some View {
        HStack(alignment: .bottom, spacing: 2) {
            bar(model.cpuUsage)
            bar(model.memoryFraction)
        }
        .frame(width: 10, height: 12)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("CPU 与内存")
        .accessibilityValue("CPU \(model.cpuLabel)，内存 \(memoryLabel)")
    }

    private var memoryLabel: String {
        model.sample.memory == nil ? "—" : model.memoryFraction.formatted(.percent.precision(.fractionLength(0)))
    }

    private func bar(_ fraction: Double) -> some View {
        ZStack(alignment: .bottom) {
            Capsule().fill(.white.opacity(0.25))
            Capsule()
                .fill(fraction > 0.85 ? Color.orange : Color.white.opacity(0.9))
                .frame(height: max(1.5, 12 * min(max(fraction, 0), 1)))
        }
        .frame(width: 4, height: 12)
        .animateChange(.sample, for: fraction)
    }
}
