import Foundation
import IOKit.ps
import SwiftUI

private final class BatteryDefaults: UserDefaults {
    var saved: [String: Data] = [:]
    override func data(forKey key: String) -> Data? { saved[key] }
    override func set(_ value: Any?, forKey key: String) { saved[key] = value as? Data }
    override func removeObject(forKey key: String) { saved[key] = nil }
}

@MainActor
private final class TestBattery: BatterySource {
    var value: BatterySnapshot = .absent
    var updatesAutomatically = true
    var reads = 0
    var observer: (@MainActor @Sendable () -> Void)?
    var stops = 0
    func read() -> BatterySnapshot { reads += 1; return value }
    func observe(_ changed: @escaping @MainActor @Sendable () -> Void) {
        precondition(observer == nil)
        observer = changed
    }
    func stop() { stops += 1; observer = nil }
}

@main
struct BatteryChecks {
    @MainActor
    static func main() {
        let defaults = BatteryDefaults()
        let source = TestBattery()
        let model = BatteryModule(defaults: defaults, source: source)
        _ = model.makeExpandedView()
        _ = model.makeSettingsView()
        precondition(model.makeCompactTrailingView() != nil)
        precondition(model.id == "battery" && !model.isEnabledByDefault)
        model.panelVisibilityDidChange(isVisible: true)
        model.activationDidChange(isActive: true)
        model.refresh()
        precondition(source.reads == 0 && source.observer == nil)
        model.panelVisibilityDidChange(isVisible: true)
        model.panelVisibilityDidChange(isVisible: true)
        precondition(source.reads == 1 && model.snapshot == .absent)
        precondition(!model.needsRefresh)
        let oldCallback = source.observer!
        let ups = [kIOPSTypeKey: kIOPSUPSType]
        let absent: [String: Any] = [kIOPSTypeKey: kIOPSInternalBatteryType, kIOPSIsPresentKey: false]
        precondition(BatterySnapshot.decode([ups, absent]) == .absent)

        var battery: [String: Any] = [
            kIOPSTypeKey: kIOPSInternalBatteryType, kIOPSPowerSourceStateKey: kIOPSBatteryPowerValue,
            kIOPSIsChargingKey: false, kIOPSCurrentCapacityKey: 9, kIOPSMaxCapacityKey: 60,
            kIOPSTimeToEmptyKey: 75, kIOPSTimeToFullChargeKey: 12
        ]
        func update() {
            source.value = .decode([ups, absent, battery])
            source.observer?()
        }
        update()
        precondition(model.snapshot == .reading(.init(percent: 15, supply: .battery, charge: .draining, minutes: 75)))
        precondition(model.low && model.status.contains("电量低") && model.estimate?.contains("15 分钟") == true)
        model.options.lowLevel = .ten
        precondition(!model.low)
        precondition(model.status == "电池供电" && !model.needsRefresh)
        source.updatesAutomatically = false
        precondition(model.needsRefresh)
        source.updatesAutomatically = true
        let toggle = model.moduleActions[0]
        toggle.action()
        precondition(model.estimate == nil && BatteryModule(defaults: defaults, source: source).options == model.options)
        model.restoreDefaults()
        precondition(model.low && defaults.saved.isEmpty)

        battery[kIOPSPowerSourceStateKey] = kIOPSACPowerValue
        battery[kIOPSIsChargingKey] = true
        update()
        precondition(!model.low && model.estimate?.contains("12 分钟") == true)
        battery[kIOPSTimeToFullChargeKey] = -1
        update()
        precondition(model.estimate == "暂无时间估算")
        battery[kIOPSCurrentCapacityKey] = 60
        update()
        precondition(model.status.contains("已充满") && model.estimate == nil)
        battery[kIOPSCurrentCapacityKey] = 30
        battery[kIOPSIsChargingKey] = false
        update()
        precondition(model.status.contains("未在充电") && model.estimate == nil)
        battery[kIOPSMaxCapacityKey] = 0
        battery[kIOPSPowerSourceStateKey] = nil
        battery[kIOPSIsChargingKey] = nil
        update()
        precondition(model.snapshot == .reading(.init(percent: nil, supply: .unknown, charge: .unknown, minutes: nil)))
        precondition(!model.low)
        precondition(model.needsRefresh)
        source.value = .unavailable
        model.refresh()
        precondition(model.snapshot == .unavailable && model.estimate == nil)
        precondition(model.needsRefresh)
        model.panelVisibilityDidChange(isVisible: false)
        let reads = source.reads
        oldCallback()
        model.refresh()
        precondition(source.stops == 1 && source.reads == reads)
        model.panelVisibilityDidChange(isVisible: true)
        oldCallback()
        precondition(source.reads == reads + 1)
        model.activationDidChange(isActive: false)
        toggle.action()
        precondition(source.stops == 2 && source.observer == nil && model.options.showsEstimate)
        print("电池检查通过 · 可见性订阅、停用、过期回调、缺值、无电池、充电、充满和低电量")
    }
}
