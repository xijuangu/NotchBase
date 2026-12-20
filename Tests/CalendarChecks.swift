import SwiftUI

private final class CalendarPreferences: UserDefaults {
    private(set) var storage: [String: Data] = [:]
    override func data(forKey key: String) -> Data? { storage[key] }
    override func set(_ value: Any?, forKey key: String) { storage[key] = value as? Data }
    override func removeObject(forKey key: String) { storage.removeValue(forKey: key) }
}

@MainActor
private final class CalendarClock {
    var now: Date
    var zone: TimeZone

    init(_ date: Date, zone: TimeZone) {
        now = date
        self.zone = zone
    }
}

@MainActor
private final class CalendarHost: ModuleHost {
    var reveals = 0
    func reveal(for duration: Duration) -> Bool { reveals += 1; return true }
    func presentEditor(title: String, content: AnyView) -> Bool { preconditionFailure("日历不会打开编辑器") }
    func dismissEditor() {}
}

/// 刻意忽略任务取消，模拟授权框和底层查询在用户离开后才回调。
@MainActor
private final class CalendarDouble: CalendarEventSource {
    var access = CalendarAccess.undetermined
    var creations = 0
    var requests = 0
    var ranges: [DateInterval] = []
    var titles: [Bool] = []
    var result: [CalendarEntry] = []
    var suspendQuery = false
    var permission: CheckedContinuation<Bool, Never>?
    var pending: CheckedContinuation<[CalendarEntry], Never>?

    func create() -> any CalendarEventSource { creations += 1; return self }

    func requestAccess() async -> Bool {
        requests += 1
        return await withCheckedContinuation { permission = $0 }
    }

    func events(in day: DateInterval, includingTitles: Bool) async -> [CalendarEntry] {
        ranges.append(day)
        titles.append(includingTitles)
        if suspendQuery { return await withCheckedContinuation { pending = $0 } }
        return result
    }

    func answer(granted: Bool, status: CalendarAccess) {
        access = status
        let completion = permission!
        permission = nil
        completion.resume(returning: granted)
    }

    func send(_ events: [CalendarEntry]) {
        let completion = pending!
        pending = nil
        completion.resume(returning: events)
    }
}

@main
@MainActor
struct CalendarChecks {
    static func main() async {
        var local = Calendar(identifier: .gregorian)
        local.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0) -> Date {
            local.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
        }
        let clock = CalendarClock(date(2024, 1, 31, 15), zone: local.timeZone)
        let preferences = CalendarPreferences()
        let host = CalendarHost()
        let source = CalendarDouble()
        func makeModule() -> CalendarModule {
            CalendarModule(defaults: preferences, now: { clock.now }, timeZone: { clock.zone }, makeSource: source.create)
        }
        let model = makeModule()
        model.connect(to: host)
        precondition(!model.isEnabledByDefault && model.id == "calendar")
        model.connectEvents()
        _ = model.makeSettingsView()
        _ = model.makeExpandedView()
        precondition(model.moduleActions.map(\.id) == ["today", "connect"])
        model.activationDidChange(isActive: true)
        model.panelVisibilityDidChange(isVisible: true)
        precondition(model.selection == date(2024, 1, 31))
        precondition(model.monthDays.first == date(2024, 1, 1) && model.monthDays.count == 42)
        precondition(model.weekCount(in: model.monthDays) == 5)
        model.select(date(2021, 2, 1))
        precondition(model.weekCount(in: model.monthDays) == 4)
        model.select(date(2024, 9, 1))
        precondition(model.weekCount(in: model.monthDays) == 6)
        model.selectToday()
        model.options.mondayFirst = false
        precondition(model.monthDays.first == date(2023, 12, 31))
        model.options.showsTitles = false
        precondition(preferences.storage.keys.sorted() == ["modules.options.calendar"])
        let restored = makeModule()
        restored.activationDidChange(isActive: true)
        restored.panelVisibilityDidChange(isVisible: true)
        precondition(restored.options == model.options && restored.connection == .offline)
        restored.activationDidChange(isActive: false)
        model.restoreDefaults()
        precondition(preferences.storage.isEmpty)
        model.moveMonth(-1)
        precondition(model.selection == date(2023, 12, 31))
        model.moveMonth(2)
        precondition(model.selection == date(2024, 2, 29))
        model.moveMonth(1)
        precondition(model.selection == date(2024, 3, 31))
        model.moveMonth(-13)
        precondition(model.selection == date(2023, 2, 28))
        model.moduleActions.first { $0.id == "today" }!.action()
        precondition(model.selection == model.today && host.reveals == 1)
        clock.now = date(2024, 2, 1)
        model.refreshClock()
        precondition(model.today == date(2024, 2, 1) && model.selection == model.today)
        model.select(date(2024, 1, 31))
        clock.zone = TimeZone(identifier: "Asia/Shanghai")!
        model.refreshClock()
        precondition(model.calendar.component(.day, from: model.selection) == 31)
        clock.zone = local.timeZone
        model.refreshClock()
        precondition(model.selection == date(2024, 1, 31))
        model.select(date(2024, 11, 3, 10))
        precondition(model.selectedDay?.duration == 25 * 3600)
        model.select(date(2024, 3, 10, 14))
        let day = model.selectedDay!
        precondition(day.duration == 23 * 3600 && day.end == date(2024, 3, 11))
        precondition(source.creations == 0 && source.requests == 0 && source.ranges.isEmpty)

        func item(_ title: String, _ start: Date, _ end: Date, allDay: Bool = false) -> CalendarEntry {
            CalendarEntry(start: start, end: end, allDay: allDay, title: title)
        }
        let past = item("已结束", date(2024, 3, 9, 20), day.start)
        let future = item("明天", day.end, date(2024, 3, 11, 1))
        let allDay = item("全天会议", day.start, day.end, allDay: true)
        let overnight = item("昨夜开始", date(2024, 3, 9, 22), date(2024, 3, 10, 8))
        let tomorrow = item("次日结束", date(2024, 3, 10, 18), date(2024, 3, 11, 2))
        let visit = item("拜访", date(2024, 3, 10, 16), date(2024, 3, 10, 17))
        let instant = item("提醒", day.start, day.start)
        precondition(CalendarEntry.ordered([instant, future, past], in: day) == [instant])
        precondition(visit.time(in: day, calendar: local) == "16:00–17:00")
        precondition(allDay.time(in: day, calendar: local) == "全天")
        precondition(overnight.time(in: day, calendar: local) == "至 08:00")
        precondition(tomorrow.time(in: day, calendar: local) == "18:00 起")
        precondition(item("", past.start, future.end).time(in: day, calendar: local) == "跨日")
        precondition(item("", tomorrow.start, day.end).time(in: day, calendar: local) == "18:00–24:00")

        for status in [CalendarAccess.denied, .restricted] {
            source.access = status
            model.connectEvents()
            precondition(model.connection == .blocked(status) && source.requests == 0 && source.ranges.isEmpty)
        }
        source.access = .writeOnly
        model.connectEvents()
        let writeOnly = model.request!
        await waitUntil { source.permission != nil }
        source.answer(granted: false, status: .writeOnly)
        await writeOnly.value
        precondition(model.connection == .blocked(.writeOnly) && source.ranges.isEmpty)

        source.access = .undetermined
        model.moduleActions.first { $0.id == "connect" }!.action()
        let stale = model.request!
        await waitUntil { source.permission != nil }
        model.connectEvents()
        precondition(model.connection == .requesting && source.requests == 2 && host.reveals == 2)
        model.moduleActions.first { $0.id == "disconnect" }!.action()
        source.answer(granted: true, status: .full)
        await stale.value
        precondition(model.connection == .offline && source.ranges.isEmpty && stale.isCancelled)

        source.access = .undetermined
        model.connectEvents()
        let grant = model.request!
        await waitUntil { source.permission != nil }
        model.panelVisibilityDidChange(isVisible: false)
        source.answer(granted: true, status: .full)
        await grant.value
        precondition(model.connection == .connected && source.ranges.isEmpty)
        source.result = [visit, allDay, overnight, tomorrow, future, past]
        model.panelVisibilityDidChange(isVisible: true)
        await model.query?.value
        precondition(source.ranges == [day] && source.titles == [true])
        precondition(model.entries == [allDay, overnight, visit, tomorrow] && model.pageCount == 2)
        precondition(Array(model.visibleEvents) == [allDay, overnight])
        model.nextPage()
        precondition(Array(model.visibleEvents) == [visit, tomorrow])
        model.nextPage()
        precondition(model.page == 0)
        model.disconnectEvents()
        precondition(model.entries.isEmpty && model.pageCount == 0 && model.connection == .offline)
        model.connectEvents()
        await model.query?.value
        precondition(model.entries.count == 4 && source.requests == 3)
        source.result = []
        model.options.showsTitles = false
        await model.query?.value
        precondition(source.titles.last == false && model.entries.isEmpty && model.pageCount == 0)

        source.result = [visit]
        model.reload()
        await model.query?.value
        precondition(model.entries.count == 1 && model.entries[0].title.isEmpty)
        model.options.showsTitles = true
        await model.query?.value
        precondition(model.entries == [visit])

        source.suspendQuery = true
        model.reload()
        let oldDay = model.query!
        await waitUntil { source.pending != nil }
        source.suspendQuery = false
        source.result = [future]
        model.select(future.start)
        await model.query?.value
        source.send([visit])
        await oldDay.value
        precondition(oldDay.isCancelled && model.entries == [future] && source.ranges.last?.start == day.end)

        source.suspendQuery = true
        model.reload()
        let hidden = model.query!
        await waitUntil { source.pending != nil }
        model.panelVisibilityDidChange(isVisible: false)
        source.send([future])
        await hidden.value
        let previous = source.ranges.count
        model.selectToday()
        model.reload()
        precondition(hidden.isCancelled && model.entries.isEmpty && model.query == nil && source.ranges.count == previous)

        model.panelVisibilityDidChange(isVisible: true)
        let revoked = model.query!
        await waitUntil { source.pending != nil }
        source.access = .denied
        source.send([visit])
        await revoked.value
        precondition(model.connection == .blocked(.denied) && model.entries.isEmpty)

        source.access = .full
        model.connectEvents()
        let disabled = model.query!
        await waitUntil { source.pending != nil }
        model.activationDidChange(isActive: false)
        source.send([visit])
        await disabled.value
        precondition(disabled.isCancelled && model.connection == .offline && model.entries.isEmpty)
        model.activationDidChange(isActive: true)
        model.panelVisibilityDidChange(isVisible: true)
        precondition(model.query == nil && model.connection == .offline && source.requests == 3)
        source.suspendQuery = false
        model.options.showsTitles = false
        model.connectEvents()
        await model.query?.value
        precondition(model.connection == .connected)
        let reads = source.ranges.count
        model.restoreDefaults()
        precondition(model.connection == .offline && model.entries.isEmpty && source.ranges.count == reads)
        model.activationDidChange(isActive: false)
        precondition(preferences.storage.isEmpty)
        print("Calendar checks passed")
    }

    private static func waitUntil(_ condition: () -> Bool) async {
        for _ in 0..<512 {
            if condition() { return }
            await Task.yield()
        }
        preconditionFailure("未按预期调用日历替身")
    }
}
