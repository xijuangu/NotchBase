import NotchBaseSDK
import SwiftUI

@MainActor private final class TestHost: ModuleHost {
    var attempts = 0
    func reveal(for duration: Duration) -> Bool { attempts += 1; return false }
    func presentEditor(title: String, content: AnyView) -> Bool { false }
    func dismissEditor() {}
}

@MainActor private final class TestClock: FocusClock {
    var now: Duration = .zero
    var wake: Duration?
    var callback: (@MainActor () -> Void)?
    func schedule(_ time: Duration, _ fire: @escaping @MainActor () -> Void) {
        precondition(callback == nil, "应只保留一个到期任务")
        wake = time
        callback = fire
    }
    func cancel() { wake = nil; callback = nil }
    func advance(to next: Duration) {
        now = next
        if let wake, wake <= now { let fire = callback; cancel(); fire?() }
    }
}

@main @MainActor enum FocusLabChecks {
    static func main() {
        let id = "dev.notchbase.focus-test.\(UUID())"
        let prefs = UserDefaults(suiteName: id)!
        defer { prefs.removePersistentDomain(forName: id) }
        let clock = TestClock(), host = TestHost()
        let lab = FocusLabModule(clock: clock, defaults: prefs)
        lab.connect(to: host)
        lab.activationDidChange(isActive: true)
        lab.select(15)
        lab.panelVisibilityDidChange(isVisible: true)
        func perform(_ id: String) {
            guard let command = lab.moduleActions.first(where: { $0.id == id }) else { fatalError(id) }
            command.action()
        }
        perform("start")
        precondition(lab.display == "00:15" && clock.wake == .seconds(1))
        clock.advance(to: .milliseconds(2400))
        perform("pause")
        precondition(lab.display == "00:13" && clock.wake == nil)
        clock.advance(to: .seconds(10))
        perform("resume")
        lab.panelVisibilityDidChange(isVisible: false)
        precondition(clock.wake == .milliseconds(22600), "暂停后保留未满一秒的余额")
        let earlier = clock.callback
        clock.advance(to: .seconds(60))
        earlier?()
        precondition(lab.display == "00:00" && host.attempts == 1 && clock.wake == nil)
        perform("reset")
        precondition(lab.display == "00:15")
        perform("start")
        for _ in 0..<100 {
            lab.panelVisibilityDidChange(isVisible: true)
            lab.panelVisibilityDidChange(isVisible: false)
        }
        precondition(clock.wake == .seconds(75))
        let stale = clock.callback
        lab.activationDidChange(isActive: false)
        precondition(clock.wake == nil)
        clock.advance(to: .seconds(90))
        lab.activationDidChange(isActive: true)
        perform("start")
        stale?()
        precondition(host.attempts == 1 && clock.wake == .seconds(105))
        let reopened = FocusLabModule(clock: TestClock(), defaults: prefs)
        precondition(reopened.display == "00:15" && reopened.moduleActions.first?.id == "start")
        precondition(reopened.makeCompactTrailingView() != nil)
        lab.restoreDefaults()
        precondition(lab.selected == 1500 && lab.display == "00:15" && clock.wake == .seconds(105),
                     "恢复默认设置应保留本轮截止时间")
        precondition(lab.fraction == 1 && FocusLabModule(clock: TestClock(), defaults: prefs).selected == 1500)
        clock.advance(to: .seconds(95))
        perform("pause")
        lab.restoreDefaults()
        precondition(lab.display == "00:10" && lab.phase == .paused && lab.fraction == 10.0 / 15)
        perform("resume")
        clock.advance(to: .seconds(106))
        precondition(host.attempts == 2)
        perform("reset")
        precondition(lab.display == "25:00" && lab.fraction == 1)
        _ = reopened.makeExpandedView()
        _ = reopened.makeSettingsView()
        print("PASS Focus Lab · pause, hidden deadline, wake, one completion, 100 visibility cycles, disable and restore")
    }
}
