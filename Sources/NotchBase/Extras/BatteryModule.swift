import notify
import IOKit.ps
import SwiftUI

enum BatterySnapshot: Equatable {
    enum Supply: String { case battery = "电池供电", adapter = "外接电源", unknown = "供电来源未知" }
    enum Charge: String { case charging = "正在充电", full = "已充满", idle = "未在充电", draining = "使用中", unknown = "充电状态未知" }

    struct Reading: Equatable {
        let percent: Int?
        let supply: Supply
        let charge: Charge
        let minutes: Int?
    }

    case absent, unavailable
    case reading(Reading)

    static func decode(_ sources: [[String: Any]]) -> Self {
        // 只处理内置电池，外接 UPS 和配件的电量不代表 Mac 自身。
        guard let source = sources.first(where: {
            $0[kIOPSTypeKey] as? String == kIOPSInternalBatteryType && $0[kIOPSIsPresentKey] as? Bool != false
        }) else { return .absent }

        let percent: Int?
        if let current = source[kIOPSCurrentCapacityKey] as? Int,
           let maximum = source[kIOPSMaxCapacityKey] as? Int,
           maximum > 0, current >= 0, current <= maximum {
            percent = current == maximum ? 100 : min(99, Int((100 * Double(current) / Double(maximum)).rounded()))
        } else {
            percent = nil
        }

        let supply: Supply = switch source[kIOPSPowerSourceStateKey] as? String {
        case kIOPSBatteryPowerValue: .battery
        case kIOPSACPowerValue: .adapter
        default: .unknown
        }
        let charge: Charge
        var estimate: Int?
        if source[kIOPSIsChargedKey] as? Bool == true || percent == 100 {
            charge = .full
        } else if let charging = source[kIOPSIsChargingKey] as? Bool {
            if charging {
                charge = .charging
                estimate = source[kIOPSTimeToFullChargeKey] as? Int
            } else if supply == .battery {
                charge = .draining
                estimate = source[kIOPSTimeToEmptyKey] as? Int
            } else {
                charge = .idle
            }
        } else {
            charge = .unknown
        }
        return .reading(Reading(percent: percent, supply: supply, charge: charge,
                                minutes: estimate.flatMap { $0 > 0 ? $0 : nil }))
    }
}

@MainActor
protocol BatterySource: AnyObject {
    func read() -> BatterySnapshot
    func observe(_ changed: @escaping @MainActor @Sendable () -> Void)
    func stop()
}

/// IOKit 提供的电源变化事件。订阅失败时仍可在卡片中手动刷新。
@MainActor
private final class IOKitBatterySource: BatterySource {
    private var token: Int32?

    func read() -> BatterySnapshot {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return .unavailable }
        let records = list.compactMap {
            IOPSGetPowerSourceDescription(info, $0)?.takeUnretainedValue() as? [String: Any]
        }
        if records.count != list.count { return .unavailable }
        return .decode(records)
    }

    func observe(_ changed: @escaping @MainActor @Sendable () -> Void) {
        stop()
        var handle: Int32 = 0
        let status = notify_register_dispatch(kIOPSNotifyAnyPowerSource, &handle, .main) { _ in
            Task { @MainActor in changed() }
        }
        if status == NOTIFY_STATUS_OK { token = handle }
    }

    func stop() {
        if let token { notify_cancel(token) }
        token = nil
    }

    deinit {
        if let token { notify_cancel(token) }
    }
}

@MainActor
final class BatteryModule: ConfigurableModule, ModuleActionProviding, HostedModule, ObservableObject {
    let id = "battery"
    let title = "电池状态"
    let icon = "battery.100percent"
    let summary = "查看电量、供电来源和系统估算时间"
    let isEnabledByDefault = false

    struct Options: Codable, Equatable {
        enum LowLevel: Int, Codable, CaseIterable { case ten = 10, twenty = 20, thirty = 30 }
        var lowLevel = LowLevel.twenty
        var showsEstimate = true
    }

    private let store: ModuleSettingsStore<Options>
    private let source: any BatterySource
    private weak var host: (any ModuleHost)?
    private var active = false
    private var observation: UUID?
    @Published var options: Options { didSet { store.save(options) } }
    @Published private(set) var snapshot: BatterySnapshot = .unavailable

    init(defaults: UserDefaults = .standard, source: (any BatterySource)? = nil) {
        self.source = source ?? IOKitBatterySource()
        let store = ModuleSettingsStore(id, initial: Options(), defaults: defaults)
        self.store = store
        options = store.load()
    }

    func connect(to host: any ModuleHost) { self.host = host }
    func makeExpandedView() -> AnyView { AnyView(BatteryCard(model: self)) }
    func makeCompactTrailingView() -> AnyView? { AnyView(BatteryIndicator(model: self)) }
    func makeSettingsView() -> AnyView { AnyView(BatterySettings(model: self)) }
    func restoreDefaults() { options = store.initial }

    func activationDidChange(isActive: Bool) {
        active = isActive
        if !active { panelVisibilityDidChange(isVisible: false) }
    }

    func panelVisibilityDidChange(isVisible: Bool) {
        guard active && isVisible else {
            if observation != nil {
                observation = nil
                source.stop()
            }
            return
        }
        guard observation == nil else { return }
        let request = UUID()
        observation = request
        source.observe { [weak self] in
            guard let self, self.observation == request else { return }
            self.refresh()
        }
        refresh()
    }

    func refresh() {
        guard active, observation != nil else { return }
        let next = source.read()
        if snapshot != next { snapshot = next }
    }

    var moduleActions: [ModuleAction] {
        guard active else { return [] }
        return [ModuleAction(id: "toggle-estimate",
                             title: options.showsEstimate ? "隐藏时间估算" : "显示时间估算",
                             icon: "clock") { [weak self] in
            guard let self, self.active else { return }
            self.options.showsEstimate.toggle()
            self.host?.reveal(for: .seconds(3))
        }]
    }

    var low: Bool {
        guard case let .reading(reading) = snapshot, let percent = reading.percent else { return false }
        return percent <= options.lowLevel.rawValue && reading.supply == .battery && reading.charge != .charging
    }

    var status: String {
        switch snapshot {
        case .absent: return "未检测到内置电池"
        case .unavailable: return "暂时无法读取电池状态"
        case .reading(let info): return info.supply.rawValue + " · " + (low ? "电量低" : info.charge.rawValue)
        }
    }

    var estimate: String? {
        guard options.showsEstimate, case let .reading(info) = snapshot else { return nil }
        if info.percent == nil { return "系统未提供电量读数" }
        guard info.charge == .charging || info.charge == .draining else { return nil }
        guard let minutes = info.minutes else { return "暂无时间估算" }
        let hours = minutes / 60
        let rest = minutes % 60
        let time = [hours > 0 ? "\(hours) 小时" : nil, rest > 0 ? "\(rest) 分钟" : nil]
            .compactMap { $0 }.joined(separator: " ")
        return info.charge == .charging ? "预计 \(time)后充满" : "预计可用 \(time)"
    }

    var tint: Color {
        if low { return .orange }
        if case let .reading(info) = snapshot, info.charge == .charging || info.charge == .full { return .mint }
        return .cyan
    }
}

private struct BatteryCard: View {
    @ObservedObject var model: BatteryModule

    var body: some View {
        HStack(spacing: 12) {
            if case let .reading(info) = model.snapshot {
                Text(info.percent.map { "\($0)%" } ?? "—")
                    .font(.system(size: 25, weight: .semibold, design: .rounded)).monospacedDigit()
                    .foregroundStyle(model.tint)
                    .frame(width: 82, alignment: .leading)
                    .accessibilityLabel(info.percent.map { "电量 \($0)%" } ?? "电量未知")
            } else {
                Image(systemName: "powerplug").font(.system(size: 20)).foregroundStyle(.secondary)
                    .frame(width: 34).accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(model.status).font(.system(size: 12, weight: .medium))
                if case let .reading(info) = model.snapshot, let percent = info.percent {
                    ProgressView(value: Double(percent), total: 100).tint(model.tint)
                        .controlSize(.small).accessibilityHidden(true)
                }
                if let estimate = model.estimate {
                    Text(estimate).font(.system(size: 10)).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            IconButton(systemName: "arrow.clockwise", accessibilityLabel: "刷新电池状态", action: model.refresh)
        }
        .frame(minHeight: 50)
        .animateChange(.sample, for: model.snapshot)
        .animateChange(.layout, for: model.options.showsEstimate)
    }
}

private struct BatteryIndicator: View {
    @ObservedObject var model: BatteryModule

    var body: some View {
        if case let .reading(info) = model.snapshot, let percent = info.percent {
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 2).strokeBorder(model.tint.opacity(0.7))
                RoundedRectangle(cornerRadius: 1).fill(model.tint)
                    .frame(width: 10 * CGFloat(percent) / 100, height: 5).padding(.leading, 2)
            }
            .frame(width: 14, height: 9)
            .overlay {
                if info.charge == .charging {
                    Image(systemName: "bolt.fill").font(.system(size: 8, weight: .bold)).shadow(radius: 1)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("电量 \(percent)%，\(model.status)")
            .animateChange(.sample, for: percent)
        } else {
            Image(systemName: "powerplug").accessibilityLabel(model.status)
        }
    }
}

private struct BatterySettings: View {
    @ObservedObject var model: BatteryModule

    var body: some View {
        PreferenceGroup("电量显示") {
            PreferenceRow {
                Text("低电量标记")
                Spacer()
                Picker("低电量标记", selection: $model.options.lowLevel) {
                    ForEach(BatteryModule.Options.LowLevel.allCases, id: \.self) { level in
                        Text("\(level.rawValue)%").tag(level)
                    }
                }
                .labelsHidden().frame(width: 92)
            }
            Divider()
            PreferenceRow { PreferenceToggle("显示系统估算时间", isOn: $model.options.showsEstimate) }
        }
        Text("只在卡片或紧凑指示可见时读取内置电池。低电量标记只改变面板显示，不发送通知。")
            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}
