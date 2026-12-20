import Foundation
import SwiftUI

private final class TimerDefaults: UserDefaults {
    var saved: [String: Data] = [:]
    override func data(forKey key: String) -> Data? { saved[key] }
    override func set(_ value: Any?, forKey key: String) { saved[key] = value as? Data }
    override func removeObject(forKey key: String) { saved[key] = nil }
}

@MainActor
private final class TestClock: FocusTimerClock {
    var now: Duration = .zero
    var wake: Duration?
    var pending: (@MainActor () -> Void)?
    var schedules = 0

    func schedule(at instant: Duration, _ action: @escaping @MainActor () -> Void) {
        precondition(instant > now)
        schedules += 1
        wake = instant
        pending = action
    }

    func cancel() {
        wake = nil
        pending = nil
    }

    /// 模拟系统睡眠或线程繁忙。只投递当前到期的唤醒，不补发中间错过的秒数。
    func advance(to instant: Duration) {
        precondition(instant >= now)
        now = instant
        guard let wake, wake <= now else { return }
        let callback = pending
        cancel()
        callback?()
    }
}

@MainActor
private final class TimerHost: ModuleHost {
    var requests: [Duration] = []
    func reveal(for duration: Duration) -> Bool { requests.append(duration); return false }
    func presentEditor(title: String, content: AnyView) -> Bool { fatalError("不应打开编辑器") }
    func dismissEditor() { fatalError("不应操作编辑器") }
}

@main
struct FocusTimerChecks {
    @MainActor
    static func main() throws {
        let defaults = TimerDefaults()
        let clock = TestClock()
        let host = TimerHost()
        let model = FocusTimerModule(defaults: defaults, clock: clock)
        model.connect(to: host)
        _ = model.makeExpandedView()
        _ = model.makeSettingsView()
        precondition(model.id == "focus-timer" && !model.isEnabledByDefault && model.makeCompactTrailingView() != nil)
        precondition(model.disableWarning == nil && model.quitWarning == nil)
        model.start(.focus)
        precondition(clock.schedules == 0 && model.moduleActions.isEmpty)
        model.activationDidChange(isActive: true)
        precondition(model.timeLabel == "25:00" && model.state == .ready)
        let begin = model.moduleActions[0]
        begin.action()
        precondition(model.disableWarning != nil && model.quitWarning != nil)
        precondition(model.state == .running && model.phase == .focus && clock.wake == .seconds(1500))
        model.start(.rest)
        precondition(clock.schedules == 1 && model.phase == .focus)

        let stale = clock.pending!
        model.panelVisibilityDidChange(isVisible: true)
        model.panelVisibilityDidChange(isVisible: true)
        stale()
        precondition(clock.wake == .seconds(1) && clock.schedules == 2)
        clock.advance(to: .milliseconds(1610))
        precondition(clock.wake == .seconds(2) && model.timeLabel == "24:59")
        model.moduleActions[0].action()
        precondition(clock.pending == nil && model.state == .paused)
        precondition(model.disableWarning != nil)
        clock.advance(to: .milliseconds(2110))
        model.moduleActions[0].action()
        precondition(clock.wake == .milliseconds(2500) && model.state == .running)
        model.panelVisibilityDidChange(isVisible: false)
        precondition(clock.wake == .milliseconds(1_500_500))
        model.options.focusMinutes = 50
        model.options.restMinutes = 1
        precondition(FocusTimerModule(defaults: defaults, clock: TestClock()).options == model.options)
        let before = clock.schedules
        clock.advance(to: .milliseconds(1_300_700))
        precondition(clock.schedules == before && host.requests.isEmpty)
        model.panelVisibilityDidChange(isVisible: true)
        precondition(model.secondsLeft == 200 && model.timeLabel == "03:20")
        precondition(clock.wake == .milliseconds(1_301_500) && model.progress > 0.86 && model.progress < 0.87)
        model.panelVisibilityDidChange(isVisible: false)
        let expired = clock.pending!
        clock.advance(to: .seconds(1600))
        expired()
        model.panelVisibilityDidChange(isVisible: true)
        precondition(host.requests == [.seconds(4)] && model.state == .finished && model.timeLabel == "00:00")
        precondition(clock.pending == nil && model.progress == 1)
        precondition(model.durationLabel == "25 分钟" && model.nextLabel == "休息 1 分钟")
        precondition(model.disableWarning == nil && model.quitWarning == nil)

        // 到点后不自动开始下一轮。恢复偏好不改变正在运行的一轮。
        model.moduleActions[1].action()
        precondition(model.phase == .rest && model.timeLabel == "01:00")
        model.restoreDefaults()
        precondition(defaults.saved.isEmpty && model.timeLabel == "01:00")
        let oldRest = clock.pending!
        precondition(model.moduleActions.map(\.id) == ["pause"])
        model.moduleActions[0].action()
        precondition(model.moduleActions.map(\.id) == ["resume", "reset"])
        model.moduleActions[1].action()
        oldRest()
        precondition(model.phase == .focus && model.state == .ready && model.timeLabel == "25:00" && clock.pending == nil)
        model.start(.rest)
        let oldWake = clock.pending!
        model.activationDidChange(isActive: false)
        begin.action()
        model.activationDidChange(isActive: true)
        oldWake()
        precondition(clock.pending == nil && model.state == .ready && host.requests.count == 1)
        model.start(.rest)
        clock.now += .seconds(300) // 到期与暂停在同一轮事件中相遇。
        model.pause()
        precondition(model.state == .finished && host.requests.count == 2 && clock.pending == nil)
        precondition(model.durationLabel == "5 分钟" && model.nextLabel == "专注 25 分钟")
        let invalid = FocusTimerModule.Options(focusMinutes: .max, restMinutes: -1)
        defaults.set(try JSONEncoder().encode(invalid), forKey: "modules.options.focus-timer")
        let restored = FocusTimerModule(defaults: defaults, clock: TestClock())
        precondition(restored.timeLabel == "120:00" && restored.options.restMinutes == 1)
        print("专注计时检查通过 · 单次唤醒、暂停精度、休眠校准、到期一次、下一轮时长、偏好边界和中止提醒")
    }
}
