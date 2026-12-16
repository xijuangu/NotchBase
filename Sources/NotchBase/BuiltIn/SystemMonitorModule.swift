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
final class SystemMonitorModule: ConfigurableModule, ObservableObject {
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

    /// 整体 CPU 占用，0...1。
    @Published private(set) var cpuUsage: Double = 0
    /// 每个核心的占用，0...1。
    @Published private(set) var coreUsage: [Double] = []
    /// 已用内存，字节。
    @Published private(set) var memoryUsed: UInt64 = 0
    /// 物理内存总量，字节。
    let memoryTotal: UInt64 = ProcessInfo.processInfo.physicalMemory
    /// 应用内存（匿名页），字节。
    @Published private(set) var memoryApp: UInt64 = 0
    /// 联动内存，字节。
    @Published private(set) var memoryWired: UInt64 = 0
    /// 压缩内存，字节。
    @Published private(set) var memoryCompressed: UInt64 = 0

    private var samplingTask: Task<Void, Never>?
    private var previousTicks: [CPUTicks] = []

    /// 已用内存占总量的比例，0...1。
    var memoryFraction: Double {
        memoryTotal > 0 ? Double(memoryUsed) / Double(memoryTotal) : 0
    }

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
        guard samplingTask == nil else { return }
        Log.debug("system monitor sampling started")
        samplingTask = Task { @MainActor [weak self] in
            guard let self else { return }
            var isFirstSample = true
            while !Task.isCancelled {
                sample()
                // 第一次采样没有差值，隔一小会儿再采一次，尽快出第一个读数。
                try? await Task.sleep(for: .milliseconds(isFirstSample ? 250 : options.interval.rawValue))
                isFirstSample = false
            }
        }
    }

    private func stopSampling() {
        guard samplingTask != nil else { return }
        samplingTask?.cancel()
        samplingTask = nil
        previousTicks = []
        Log.debug("system monitor sampling stopped")
    }

    private func sample() {
        if let ticks = Self.readCPUTicks() {
            if !previousTicks.isEmpty, previousTicks.count == ticks.count {
                var cores: [Double] = []
                cores.reserveCapacity(ticks.count)
                var busyTotal: UInt64 = 0
                var tickTotal: UInt64 = 0
                for (previous, current) in zip(previousTicks, ticks) {
                    let busy = current.busy &- previous.busy
                    let total = current.total &- previous.total
                    cores.append(total > 0 ? Double(busy) / Double(total) : 0)
                    busyTotal += UInt64(busy)
                    tickTotal += UInt64(total)
                }
                coreUsage = cores
                cpuUsage = tickTotal > 0 ? Double(busyTotal) / Double(tickTotal) : 0
            }
            previousTicks = ticks
        }

        if let memory = Self.readMemory() {
            memoryApp = memory.app
            memoryWired = memory.wired
            memoryCompressed = memory.compressed
            memoryUsed = memory.app + memory.wired + memory.compressed
        }
    }

    private static func readCPUTicks() -> [CPUTicks]? {
        var info: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0
        var coreCount: natural_t = 0
        let result = host_processor_info(
            mach_host_self(),
            processor_flavor_t(PROCESSOR_CPU_LOAD_INFO),
            &coreCount,
            &info,
            &infoCount
        )
        guard result == KERN_SUCCESS, let info else { return nil }
        defer {
            let size = vm_size_t(infoCount) * vm_size_t(MemoryLayout<natural_t>.stride)
            vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: info)), size)
        }

        var ticks: [CPUTicks] = []
        ticks.reserveCapacity(Int(coreCount))
        for core in 0..<Int(coreCount) {
            let base = core * Int(CPU_STATE_MAX)
            ticks.append(
                CPUTicks(
                    user: UInt32(bitPattern: info[base + Int(CPU_STATE_USER)]),
                    system: UInt32(bitPattern: info[base + Int(CPU_STATE_SYSTEM)]),
                    idle: UInt32(bitPattern: info[base + Int(CPU_STATE_IDLE)]),
                    nice: UInt32(bitPattern: info[base + Int(CPU_STATE_NICE)])
                )
            )
        }
        return ticks
    }

    private static func readMemory() -> (app: UInt64, wired: UInt64, compressed: UInt64)? {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.stride / MemoryLayout<natural_t>.stride)
        let result = withUnsafeMutablePointer(to: &stats) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), host_flavor_t(HOST_VM_INFO64), $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }

        // 页计数以虚拟内存页为单位，页大小用 host_page_size 取（Apple Silicon 上是 16384）。
        var pageSize: vm_size_t = 0
        guard host_page_size(mach_host_self(), &pageSize) == KERN_SUCCESS else { return nil }

        let bytesPerPage = UInt64(pageSize)
        return (
            app: UInt64(stats.internal_page_count) * bytesPerPage,
            wired: UInt64(stats.wire_count) * bytesPerPage,
            compressed: UInt64(stats.compressor_page_count) * bytesPerPage
        )
    }
}

/// 一个核心的累计 tick。计数会回绕，差值用 `&-`。
private struct CPUTicks {
    var user: UInt32
    var system: UInt32
    var idle: UInt32
    var nice: UInt32

    var busy: UInt32 { user &+ system &+ nice }
    var total: UInt32 { busy &+ idle }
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
                    Text(model.coreUsage.isEmpty ? "—" : model.cpuUsage.formatted(.percent.precision(.fractionLength(0))))
                        .font(.system(size: 24, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .contentTransition(.opacity)
                        .animateChange(.sample, for: (model.cpuUsage * 100).rounded())
                }
                .frame(width: 84, alignment: .leading)
                if model.options.showsCores {
                    coreBars
                } else {
                    ProgressView(value: min(1, model.cpuUsage))
                        .tint(.mint).accessibilityLabel("CPU 总占用")
                        .animateChange(.sample, for: model.cpuUsage)
                }
            }
            Divider()
            VStack(alignment: .leading, spacing: 7) {
                HStack(alignment: .firstTextBaseline) {
                    Text("已用内存").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Text(Self.gb(model.memoryUsed) + " / " + Self.gb(model.memoryTotal) + " GB")
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .contentTransition(.opacity)
                        .animateChange(.sample, for: Self.gb(model.memoryUsed))
                }
                GeometryReader { proxy in
                    let scale = proxy.size.width / CGFloat(max(1, model.memoryTotal))
                    HStack(spacing: 0) {
                        if model.options.showsMemoryBreakdown {
                            Color.mint.frame(width: scale * CGFloat(model.memoryApp))
                            Color.cyan.frame(width: scale * CGFloat(model.memoryWired))
                            Color.indigo.frame(width: scale * CGFloat(model.memoryCompressed))
                        } else {
                            Color.mint.frame(width: min(proxy.size.width, scale * CGFloat(model.memoryUsed)))
                        }
                        Spacer(minLength: 0)
                    }
                }
                .frame(height: 7)
                .animateChange(.sample, for: [model.memoryUsed, model.memoryApp, model.memoryWired, model.memoryCompressed])
                .background(.white.opacity(0.1))
                .clipShape(Capsule())
                .accessibilityHidden(true)
                if model.options.showsMemoryBreakdown {
                    HStack {
                        legend("应用", model.memoryApp, .mint)
                        Spacer()
                        legend("联动", model.memoryWired, .cyan)
                        Spacer()
                        legend("压缩", model.memoryCompressed, .indigo)
                    }
                }
            }
        }
        .animateChange(.layout, for: model.options.showsCores)
        .animateChange(.layout, for: model.options.showsMemoryBreakdown)
    }

    private func legend(_ label: String, _ bytes: UInt64, _ color: Color) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(label + " " + Self.gb(bytes) + " GB").monospacedDigit().foregroundStyle(.white.opacity(0.66))
        }
        .font(.system(size: 10))
    }

    private var coreBars: some View {
        HStack(alignment: .bottom, spacing: 4) {
            let values = model.coreUsage.isEmpty
                ? Array(repeating: 0.0, count: ProcessInfo.processInfo.activeProcessorCount)
                : model.coreUsage
            ForEach(Array(values.enumerated()), id: \.offset) { i, value in
                ZStack(alignment: .bottom) {
                    RoundedRectangle(cornerRadius: 3).fill(.white.opacity(0.085))
                    RoundedRectangle(cornerRadius: 3)
                        .fill(value > 0.85 ? Color.orange : Color.mint)
                        .frame(height: max(2, 36 * min(max(value, 0), 1)))
                }
                .accessibilityElement()
                .accessibilityLabel("核心 \(i + 1)")
                .accessibilityValue(value.formatted(.percent))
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
