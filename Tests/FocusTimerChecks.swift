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
private final class TimerHost: ModuleHost, CompactNoticeHost {
    var requests: [CompactNotice] = []
    func post(_ notice: CompactNotice) -> (any CompactNoticeTicket)? {
        requests.append(notice)
        return nil // 静音时保留卡片中的结果
    }
    func reveal(for duration: Duration) -> Bool { fatalError("到期时应保留当前面板和焦点") }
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
        precondition(model.id == "dev.notchbase.focus-timer" && !model.isEnabledByDefault && model.makeCompactTrailingView() != nil)
        precondition(model.disableWarning == nil && model.quitWarning == nil)
        model.start(.focus)
        precondition(clock.schedules == 0 && model.moduleActions.isEmpty)
        model.activationDidChange(isActive: true)
        precondition(model.timeLabel == "00:25:00" && model.state == .ready)
        precondition(model.moduleActions.map(\.id) == ["focus", "rest"])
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
        precondition(clock.wake == .seconds(2) && model.timeLabel == "00:24:59")
        model.moduleActions[0].action()
        precondition(clock.pending == nil && model.state == .paused)
        precondition(model.disableWarning != nil)
        clock.advance(to: .milliseconds(2110))
        model.moduleActions[0].action()
        precondition(clock.wake == .milliseconds(2500) && model.state == .running)
        model.panelVisibilityDidChange(isVisible: false)
        precondition(clock.wake == .milliseconds(1_500_500))
        model.options.focusSeconds = 3_601
        model.options.restSeconds = 61
        precondition(FocusTimerModule(defaults: defaults, clock: TestClock()).options == model.options)
        let before = clock.schedules
        clock.advance(to: .milliseconds(1_300_700))
        precondition(clock.schedules == before && host.requests.isEmpty)
        model.panelVisibilityDidChange(isVisible: true)
        precondition(model.secondsLeft == 200 && model.timeLabel == "00:03:20")
        precondition(clock.wake == .milliseconds(1_301_500) && model.progress > 0.86 && model.progress < 0.87)
        model.panelVisibilityDidChange(isVisible: false)
        let expired = clock.pending!
        clock.advance(to: .seconds(1600))
        expired()
        model.panelVisibilityDidChange(isVisible: true)
        precondition(host.requests.count == 1 && model.state == .finished && model.timeLabel == "00:00:00")
        precondition(host.requests[0].left?.text == "专注结束" && host.requests[0].right?.text == "25 分钟")
        precondition(clock.pending == nil && model.progress == 1)
        precondition(model.durationLabel == "00:25:00" && model.nextLabel == "休息 00:01:01")
        precondition(model.disableWarning == nil && model.quitWarning == nil)

        // 到点后不自动开始下一轮。恢复偏好不改变正在运行的一轮。
        model.moduleActions[1].action()
        precondition(model.phase == .rest && model.timeLabel == "00:01:01")
        model.restoreDefaults()
        precondition(defaults.saved.isEmpty && model.timeLabel == "00:01:01")
        let oldRest = clock.pending!
        precondition(model.moduleActions.map(\.id) == ["pause"])
        model.moduleActions[0].action()
        precondition(model.moduleActions.map(\.id) == ["resume", "reset"])
        model.moduleActions[1].action()
        oldRest()
        precondition(model.phase == .rest && model.state == .ready && model.timeLabel == "00:01:01" && clock.pending == nil)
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
        precondition(host.requests[1].left?.text == "休息结束" && host.requests[1].right?.text == "5 分钟")
        precondition(model.durationLabel == "00:05:00" && model.nextLabel == "专注 00:25:00")
        try checkMigration()
        checkCardAdjustments()
        checkRepeat()
        checkSeconds()
        print("专注计时检查通过 · 时分秒、双模式、旧偏好迁移、重用本轮类型与时长、暂停精度、单次唤醒、休眠校准、到期一次和中止提醒")
    }

    @MainActor
    private static func checkRepeat() {
        let clock = TestClock()
        let defaults = TimerDefaults()
        let timer = FocusTimerModule(defaults: defaults, clock: clock)
        timer.activationDidChange(isActive: true)
        timer.chooseSeconds(843, for: .focus)
        timer.selectPhase(.rest)
        timer.chooseSeconds(450, for: .rest)
        timer.start(.rest)
        clock.advance(to: .seconds(450))
        precondition(timer.state == .finished && timer.resetLabel.contains("00:07:30"))
        precondition(timer.moduleActions.last?.title.contains("00:07:30") == true)
        timer.reset()
        precondition(timer.phase == .rest && timer.state == .ready && timer.secondsLeft == 450)
        precondition(clock.pending == nil && timer.nextLabel == "专注 00:14:03")
        timer.start(.rest)
        clock.advance(to: .seconds(451))
        timer.adjustSeconds(by: 2)
        timer.pause()
        timer.reset()
        precondition(timer.secondsLeft == 452 && timer.phase == .rest && clock.pending == nil)
        timer.start(.focus)
        clock.advance(to: .seconds(1294))
        precondition(timer.state == .finished)
        timer.reset()
        precondition(timer.phase == .focus && timer.secondsLeft == 843 && timer.nextLabel == "休息 00:07:32")
        precondition(defaults.saved.isEmpty && clock.pending == nil)
        timer.activationDidChange(isActive: false)
    }

    @MainActor
    private static func checkMigration() throws {
        let defaults = TimerDefaults()
        func load(_ values: [String: Int]) throws -> FocusTimerModule.Options {
            defaults.set(try JSONEncoder().encode(values), forKey: "modules.options.focus-timer")
            return FocusTimerModule(defaults: defaults, clock: TestClock()).options
        }
        let previous = try load(["focusMinutes": 75, "restMinutes": 12])
        precondition(previous == .init(focusSeconds: 4_500, restSeconds: 720))
        // 旧值先按旧的分钟范围校正，避免极端整数转秒时溢出。
        let longFocus = try load(["focusMinutes": .max, "restMinutes": -1])
        let longRest = try load(["focusMinutes": 0, "restMinutes": .max])
        precondition(longFocus == .init(focusSeconds: 7_200, restSeconds: 60))
        precondition(longRest == .init(focusSeconds: 60, restSeconds: 3_600))
        let current = try load(["focusSeconds": 0, "restSeconds": .max])
        precondition(current == .init(focusSeconds: 1, restSeconds: 359_999))
    }

    @MainActor
    private static func checkCardAdjustments() {
        let defaults = TimerDefaults()
        let clock = TestClock()
        let host = TimerHost()
        let timer = FocusTimerModule(defaults: defaults, clock: clock)
        timer.connect(to: host)
        timer.activationDidChange(isActive: true)
        timer.chooseSeconds(359_999, for: .focus)
        timer.adjustSeconds(by: 1)
        precondition(timer.timeLabel == "99:59:59")
        timer.chooseSeconds(900, for: .focus)
        timer.adjustSeconds(by: -60)
        timer.selectPhase(.rest)
        timer.chooseSeconds(359_999, for: .rest)
        timer.adjustSeconds(by: 3_600)
        precondition(timer.timeLabel == "99:59:59")
        timer.chooseSeconds(59, for: .rest)
        timer.adjustSeconds(by: 1)
        precondition(timer.timeLabel == "00:01:00")
        timer.selectPhase(.focus)
        timer.panelVisibilityDidChange(isVisible: true)
        timer.panelVisibilityDidChange(isVisible: false)
        precondition(timer.timeLabel == "00:14:00" && clock.schedules == 0 && defaults.saved.isEmpty)
        precondition(timer.moduleActions[0].title.contains("00:14:00"))
        precondition(timer.moduleActions[1].title.contains("00:01:00"))
        timer.moduleActions[0].action()
        let old = clock.pending!
        clock.advance(to: .milliseconds(90_250))
        timer.adjustSeconds(by: 60)
        old()
        precondition(clock.wake == .seconds(900) && timer.timeLabel == "00:13:30")
        precondition(timer.state == .running && abs(timer.progress - 0.1) < 0.00001)
        timer.pause()
        timer.adjustSeconds(by: -60)
        precondition(timer.state == .paused && clock.pending == nil && timer.timeLabel == "00:12:30")
        clock.advance(to: .seconds(200))
        timer.resume()
        precondition(clock.wake == .milliseconds(949_750))
        clock.advance(to: .seconds(900))
        timer.adjustSeconds(by: -60) // 隐藏时屏幕读数可能过期，不能把正在计时的一轮减到零。
        precondition(clock.wake == .milliseconds(949_750) && timer.state == .running)
        clock.advance(to: .seconds(950))
        precondition(timer.durationLabel == "00:14:00" && timer.nextLabel == "休息 00:01:00")
        precondition(host.requests.first?.right?.text == "14 分钟")
        timer.prepareNext()
        precondition(timer.phase == .rest && timer.timeLabel == "00:01:00")
        timer.start(.rest)
        clock.now += .seconds(60)
        timer.adjustSeconds(by: 1)
        precondition(timer.state == .finished && clock.pending == nil && host.requests.count == 2)
        timer.reset()
        precondition(timer.phase == .rest && timer.state == .ready && timer.timeLabel == "00:01:00")
        precondition(timer.nextLabel == "专注 00:25:00" && defaults.saved.isEmpty && clock.pending == nil)
        timer.selectPhase(.rest)
        timer.chooseSeconds(90, for: .rest)
        timer.start(.focus)
        timer.pause()
        timer.reset()
        precondition(timer.nextLabel == "休息 00:01:30")
        timer.chooseSeconds(10, for: .focus)
        timer.options.focusSeconds = 3_605
        precondition(timer.timeLabel == "01:00:05")
        timer.adjustSeconds(by: 1)
        timer.activationDidChange(isActive: false)
        timer.activationDidChange(isActive: true)
        precondition(timer.timeLabel == "01:00:05" && timer.nextLabel == "休息 00:05:00")
    }

    @MainActor
    private static func checkSeconds() {
        let clock = TestClock()
        let timer = FocusTimerModule(defaults: TimerDefaults(), clock: clock)
        timer.activationDidChange(isActive: true)
        let startFocus = timer.moduleActions[0]
        timer.chooseSeconds(0, for: .focus)
        timer.adjustSeconds(by: -1)
        startFocus.action()
        precondition(timer.state == .ready && clock.pending == nil && timer.timeLabel == "00:00:00")
        precondition(timer.moduleActions.map(\.id) == ["rest"])
        timer.adjustSeconds(by: 3_600)
        precondition(timer.timeLabel == "01:00:00")
        timer.adjustSeconds(by: -1)
        precondition(timer.timeLabel == "00:59:59")
        timer.adjustSeconds(by: -3_599)
        timer.adjustSeconds(by: 1)
        timer.start(.focus)
        precondition(clock.wake == .seconds(1))
        clock.advance(to: .milliseconds(250))
        timer.adjustSeconds(by: -1)
        precondition(clock.wake == .seconds(1) && timer.state == .running)
        timer.adjustSeconds(by: 1)
        precondition(clock.wake == .seconds(2))
        timer.pause()
        timer.adjustSeconds(by: -1)
        timer.adjustSeconds(by: -1)
        precondition(timer.timeLabel == "00:00:01" && timer.state == .paused && clock.pending == nil)
        clock.advance(to: .seconds(10))
        timer.resume()
        precondition(clock.wake == .milliseconds(10_750))
        clock.advance(to: .milliseconds(10_750))
        precondition(timer.state == .finished && timer.durationLabel == "00:00:01")

        // 上限作用于剩余时间。隐藏时按实际期限计算，已经过的时间可加回。
        timer.prepareNext()
        timer.chooseSeconds(359_999, for: .rest)
        timer.start(.rest)
        let initialDeadline = clock.wake!
        clock.advance(to: clock.now + .seconds(1))
        timer.adjustSeconds(by: 1)
        precondition(clock.wake == initialDeadline + .seconds(1) && timer.timeLabel == "99:59:59")
        timer.adjustSeconds(by: 1)
        precondition(clock.wake == initialDeadline + .seconds(1))
    }
}
