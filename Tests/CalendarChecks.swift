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
    var occupied = false
    func reveal(for duration: Duration) -> Bool { reveals += 1; return true }
    func presentEditor(title: String, content: AnyView) -> Bool {
        guard !occupied else { return false }
        occupied = true
        return true
    }
    func dismissEditor() { occupied = false }
}

/// 刻意忽略任务取消，模拟授权框和底层查询在用户离开后才回调。
@MainActor
private final class CalendarDouble: CalendarManaging {
    var access = CalendarAccess.undetermined
    var creations = 0
    var requests = 0
    var ranges: [DateInterval] = []
    var titles: [Bool] = []
    var result: [CalendarEntry] = []
    var suspendQuery = false
    var permission: CheckedContinuation<Bool, Never>?
    var pending: CheckedContinuation<[CalendarEntry], Never>?
    var restriction: String?
    var conflict = false
    var edits: [CalendarDraft?] = []
    var references: [CalendarReference?] = []

    func detail(for reference: CalendarReference?, initial: CalendarDraft) async throws -> CalendarDetail {
        let draft = reference.map { CalendarDraft(title: "完整标题", start: $0.start, end: $0.end, allDay: true) }
        return CalendarDetail(calendarID: "local", name: "测试日历", draft: draft ?? initial, restriction: restriction)
    }

    func apply(_ draft: CalendarDraft?, replacing reference: CalendarReference?, in calendarID: String) async throws {
        precondition(calendarID == "local")
        if conflict { throw CalendarIssue.changed }
        references.append(reference)
        edits.append(draft)
    }

    func create() -> any CalendarEventSource { creations += 1; return self }

    func requestAccess() async -> Bool {
        requests += 1
        return await withCheckedContinuation { permission = $0 }
    }

    func events(in month: DateInterval, includingTitles: Bool) async -> [CalendarEntry] {
        ranges.append(month)
        titles.append(includingTitles)
        if suspendQuery { return await withCheckedContinuation { pending = $0 } }
        return result.filter { $0.start < month.end && ($0.end > month.start || $0.start == month.start) }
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
        precondition(!model.isEnabledByDefault && model.id == "dev.notchbase.calendar")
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

        // 洛杉矶春季跳过 02:30，秋季回拨后重选同一天要保留第二次 01:30。
        let halfPastTwo = date(2024, 3, 9, 2).addingTimeInterval(1800)
        precondition(local.placing(halfPastTwo, on: day.end) == date(2024, 3, 11, 2).addingTimeInterval(1800))
        precondition(local.placing(halfPastTwo, on: day.start) == date(2024, 3, 10, 3).addingTimeInterval(1800))
        let fall = date(2024, 11, 3)
        let secondOccurrence = fall.addingTimeInterval(150 * 60)
        precondition(local.placing(secondOccurrence, on: fall) == secondOccurrence)

        // 同样是两个相邻日期，全天含结束日，定时按实际经过的小时数计算。
        let transitions = [(day.start, day.end, "23 小时"), (date(2024, 11, 3), date(2024, 11, 4), "25 小时")]
        for (start, end, label) in transitions {
            precondition(CalendarDraft(start: start, end: end).durationLabel(in: local) == label)
            precondition(CalendarDraft(start: start, end: end, allDay: true).durationLabel(in: local) == "共 2 天")
        }
        precondition(CalendarDraft(start: day.start, end: day.start, allDay: true).durationLabel(in: local) == "共 1 天")
        for allDay in [true, false] {
            let reversed = CalendarDraft(title: "倒序", start: day.end, end: day.start, allDay: allDay)
            precondition(reversed.durationLabel(in: local) == nil && reversed.normalized(in: local) == nil)
        }
        let durations: [(TimeInterval, String?)] = [(0, nil), (30, "不到 1 分钟"), (1800, "30 分钟"), (5400, "1 小时 30 分钟")]
        for (seconds, label) in durations {
            let timed = CalendarDraft(start: day.start, end: day.start.addingTimeInterval(seconds))
            precondition(timed.durationLabel(in: local) == label)
        }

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
        let march = DateInterval(start: date(2024, 3, 1), end: date(2024, 4, 1))
        precondition(source.ranges == [march] && source.titles == [true])
        precondition(model.entries == [allDay, overnight, visit, tomorrow] && model.pageCount == 2)
        precondition(Array(model.visibleEvents) == [allDay, overnight])
        model.movePage(forward: true)
        precondition(Array(model.visibleEvents) == [visit, tomorrow])
        model.movePage(forward: true)
        precondition(model.page == 0)
        model.disconnectEvents()
        precondition(model.entries.isEmpty && model.pageCount == 0 && model.connection == .offline)
        model.connectEvents()
        await model.query?.value
        precondition(model.entries.count == 4 && source.requests == 3)
        source.result.append(instant)
        model.reload()
        await model.query?.value
        model.movePage(forward: false)
        precondition(model.pageCount == 3 && model.page == 2 && Array(model.visibleEvents) == [tomorrow])
        model.movePage(forward: false)
        precondition(model.page == 1 && Array(model.visibleEvents) == [instant, visit])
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
        model.movePage(forward: false)
        precondition(model.page == 0 && model.pageCount == 1 && Array(model.visibleEvents) == [visit])

        source.suspendQuery = true
        model.reload()
        let shared = model.query!
        await waitUntil { source.pending != nil }
        source.suspendQuery = false
        let readsBeforeSwitch = source.ranges.count
        model.select(future.start)
        precondition(model.query == shared && !shared.isCancelled)
        source.send([visit, future])
        await shared.value
        precondition(model.entries == [future] && source.ranges.count == readsBeforeSwitch)

        source.suspendQuery = true
        model.reload()
        let oldMonth = model.query!
        await waitUntil { source.pending != nil }
        source.suspendQuery = false
        let april = item("新月份", march.end, date(2024, 4, 1, 1))
        source.result = [april]
        model.select(april.start)
        await model.query?.value
        source.send([future])
        await oldMonth.value
        precondition(oldMonth.isCancelled && model.entries == [april] && source.ranges.last?.start == march.end)

        source.suspendQuery = true
        model.reload()
        let hidden = model.query!
        await waitUntil { source.pending != nil }
        model.panelVisibilityDidChange(isVisible: false)
        source.send([april])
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
        await checkMonthCache(first: date(2027, 1, 1), second: date(2027, 1, 2), calendar: local)
        await checkRetention(first: date(2027, 1, 1), calendar: local)
        await checkManagement(day: day, calendar: local)
        print("日历检查通过 · 月历、按需授权、月缓存、淘汰与隐私、撤销和迟到查询、新建、全天跨日、编辑冲突、只读、确认删除和草稿保护")
    }

    private static func checkMonthCache(first: Date, second: Date, calendar: Calendar) async {
        let source = CalendarDouble()
        source.access = .full
        let event = CalendarEntry(start: first, end: second, allDay: true, title: "元旦安排")
        let february = calendar.date(byAdding: .month, value: 1, to: first)!
        let crossing = CalendarEntry(start: february.addingTimeInterval(-3600), end: february.addingTimeInterval(3600),
                                     allDay: false, title: "跨月安排")
        source.result = [event, crossing]
        let model = CalendarModule(defaults: CalendarPreferences(), now: { first },
                                   timeZone: { calendar.timeZone }, makeSource: source.create)
        model.activationDidChange(isActive: true)
        defer { model.activationDidChange(isActive: false) }
        model.panelVisibilityDidChange(isVisible: true)
        model.connectEvents()
        await model.query?.value
        // 命中时同步更新，连空白日期也不进入加载态。
        for _ in 0..<3 {
            model.select(second)
            precondition(model.query == nil && model.entries.isEmpty)
            model.select(first)
            precondition(model.query == nil && model.entries == [event])
        }
        model.panelVisibilityDidChange(isVisible: false)
        precondition(model.entries.isEmpty)
        model.panelVisibilityDidChange(isVisible: true)
        precondition(model.query == nil && model.entries == [event])
        model.select(crossing.start)
        precondition(model.query == nil && model.entries == [crossing])
        precondition(source.ranges == [DateInterval(start: first, end: february)])
        model.select(february)
        await model.query?.value
        precondition(model.entries == [crossing])
        model.select(second)
        precondition(model.query == nil && model.entries.isEmpty && source.ranges.count == 2)

        let updated = CalendarEntry(start: second, end: second.addingTimeInterval(3600), allDay: false, title: "新增安排")
        source.result = [event, updated, crossing]
        model.reload()
        await model.query?.value
        precondition(source.ranges.count == 3 && model.entries == [updated])
        model.select(february)
        await model.query?.value
        precondition(source.ranges.count == 4 && model.entries == [crossing])
        model.options.showsTitles = false
        precondition(model.entries.allSatisfy { $0.title.isEmpty })
        await model.query?.value
        let reads = source.ranges.count
        model.select(second)
        precondition(model.entries.allSatisfy { $0.title.isEmpty })
        await model.query?.value
        precondition(source.ranges.count == reads + 1 && source.titles.last == false)
        precondition(model.entries.count == 1 && model.entries[0].title.isEmpty)

        model.options.showsTitles = true
        await model.query?.value
        precondition(model.entries == [updated])
        model.select(february)
        await model.query?.value
        precondition(model.entries == [crossing])
        model.select(first)
        precondition(model.query == nil && model.entries == [event])
        source.access = .denied
        model.select(second)
        precondition(model.connection == .blocked(.denied) && model.entries.isEmpty && model.query == nil)

        // 授权恢复及手动断开重连后，不能从其他月份恢复旧连接下的标题。
        source.access = .full
        source.result = [updated]
        model.connectEvents()
        await model.query?.value
        precondition(model.entries == [updated])
        model.select(february)
        precondition(model.entries.isEmpty)
        await model.query?.value
        precondition(model.entries.isEmpty)
        model.disconnectEvents()
        source.result = []
        model.connectEvents()
        await model.query?.value
        model.select(second)
        precondition(model.entries.isEmpty)
        await model.query?.value
        precondition(model.entries.isEmpty)
    }

    private static func checkRetention(first: Date, calendar: Calendar) async {
        let clock = CalendarClock(first, zone: calendar.timeZone)
        let source = CalendarDouble()
        source.access = .full
        let model = CalendarModule(defaults: CalendarPreferences(), now: { clock.now },
                                   timeZone: { clock.zone }, makeSource: source.create)
        model.activationDidChange(isActive: true)
        defer { model.activationDidChange(isActive: false) }
        model.panelVisibilityDidChange(isVisible: true)
        model.connectEvents()
        await model.query?.value
        let months = (0...12).map { calendar.date(byAdding: .month, value: $0, to: first)! }
        for month in months[1..<12] {
            model.select(month)
            await model.query?.value
        }
        precondition(source.ranges == (0..<12).map { DateInterval(start: months[$0], end: months[$0 + 1]) })
        // 重访一月再加载第十三个月，最久未访问的二月应被淘汰。
        model.select(first)
        precondition(model.query == nil)
        model.select(months[12])
        await model.query?.value
        model.select(first)
        precondition(model.query == nil && source.ranges.count == 13)
        model.select(months[1])
        await model.query?.value
        precondition(source.ranges.count == 14 && source.ranges.last?.start == months[1])

        model.panelVisibilityDidChange(isVisible: false)
        clock.now.addTimeInterval(14 * 60)
        model.panelVisibilityDidChange(isVisible: true)
        precondition(model.query == nil && source.ranges.count == 14)
        model.panelVisibilityDidChange(isVisible: false)
        clock.now.addTimeInterval(16 * 60)
        model.panelVisibilityDidChange(isVisible: true)
        await model.query?.value
        precondition(source.ranges.count == 15)
        model.select(first)
        await model.query?.value
        precondition(source.ranges.count == 16)
    }

    private static func checkManagement(day: DateInterval, calendar: Calendar) async {
        let host = CalendarHost()
        let preferences = CalendarPreferences()
        let source = CalendarDouble()
        source.access = .full
        let model = CalendarModule(defaults: preferences, now: { day.end }, timeZone: { calendar.timeZone },
                                   makeSource: source.create)
        model.connect(to: host)
        model.activationDidChange(isActive: true)
        model.panelVisibilityDidChange(isVisible: true)
        model.select(day.start)
        model.connectEvents()
        await model.query?.value
        func perform(_ key: String) -> Bool {
            guard let action = model.moduleActions.first(where: { $0.id == key }) else { return false }
            action.action()
            return true
        }
        host.occupied = true
        precondition(perform("new") && model.editor == nil && model.notice != nil)
        host.occupied = false
        precondition(perform("new"))
        let create = model.editor!
        await create.task?.value
        precondition(day.contains(create.draft.start) && create.draft.end > create.draft.start && !create.canSave)
        var moving = create.draft
        moving.moveStart(to: day.end.addingTimeInterval(-900), in: calendar)
        precondition(moving.end == day.end.addingTimeInterval(900))
        moving = CalendarDraft(title: "两天", start: day.start, end: day.end, allDay: true)
        moving.moveStart(to: day.end, in: calendar)
        precondition(moving.end == calendar.date(byAdding: .day, value: 1, to: day.end))
        create.draft.title = "  "
        create.save()
        create.confirmDeletion()
        precondition(create.task == nil && source.edits.isEmpty)
        for end in [day.end, day.end.addingTimeInterval(900)] {
            let timed = CalendarDraft(title: "夜间", start: day.end.addingTimeInterval(-1800), end: end)
            create.draft = timed
            create.setAllDay(true)
            precondition(create.draft.allDay && create.draft.end == (end == day.end ? day.start : day.end))
            create.setAllDay(false)
            precondition(create.draft == timed)
        }
        create.draft.title = "春季时钟调整"
        create.draft.end = create.draft.start
        precondition(!create.canSave)
        create.setAllDay(true)
        precondition(create.canSave && model.disableWarning != nil && model.editorCloseWarning != nil && model.quitWarning != nil)
        model.disconnectEvents()
        precondition(model.connection == .connected && model.editor === create)
        model.panelVisibilityDidChange(isVisible: false)
        create.save()
        create.save()
        await create.task?.value
        precondition(model.editor == nil && !host.occupied && source.edits.count == 1 && model.quitWarning == nil)
        precondition(source.edits[0]?.start == day.start && source.edits[0]?.end == day.end && source.references[0] == nil)
        precondition(model.selection == day.start && preferences.storage.isEmpty)

        let ref = CalendarReference(id: "fake", calendarID: "local", start: day.start, end: day.end, modified: nil)
        let item = CalendarEntry(start: day.start, end: day.end, allDay: true, title: "短标题", reference: ref)
        source.result = [item]
        model.options.showsTitles = false
        model.panelVisibilityDidChange(isVisible: true)
        await model.query?.value
        let masked = model.entries.first!
        precondition(masked.title.isEmpty && masked.reference == ref)
        source.restriction = "重复日程"
        model.showDetail(masked, perform: perform)
        let locked = model.editor!
        await locked.task?.value
        precondition(locked.draft.title == "完整标题" && locked.draft.end == day.start)
        locked.draft.title = "不能写入"
        locked.save()
        locked.confirmDeletion()
        precondition(locked.task == nil && source.edits.count == 1)
        locked.close()
        source.restriction = nil
        model.showDetail(masked, perform: perform)
        let edit = model.editor!
        await edit.task?.value
        edit.setAllDay(false)
        precondition(edit.canSave && !edit.draft.allDay && calendar.component(.hour, from: edit.draft.start) == 9)
        precondition(edit.draft.end == edit.draft.start.addingTimeInterval(1800))
        edit.setAllDay(true)
        precondition(!edit.changed && edit.warning == nil)
        edit.draft.title = "修订标题"
        edit.draft.end = day.end
        source.conflict = true
        edit.save()
        await edit.task?.value
        precondition(model.editor === edit && edit.failure != nil && edit.changed && source.edits.count == 1)
        source.conflict = false
        source.access = .denied
        edit.confirmDeletion()
        await edit.task?.value
        precondition(edit.failure == CalendarIssue.unavailable.rawValue && source.edits.count == 1)
        source.access = .full
        edit.save()
        await edit.task?.value
        await model.query?.value
        precondition(source.edits.count == 2 && source.references.last == ref && source.edits[1]?.title == "修订标题")
        precondition(source.edits[1]?.end == calendar.date(byAdding: .day, value: 1, to: day.end))
        model.showDetail(masked, perform: perform)
        let removal = model.editor!
        await removal.task?.value
        precondition(source.edits.count == 2)
        removal.confirmDeletion()
        await removal.task?.value
        precondition(source.edits.count == 3 && source.edits[2] == nil && source.references.last == ref)
        precondition(perform("new"))
        let stale = model.editor!
        await stale.task?.value
        stale.draft.title = "旧窗口"
        model.activationDidChange(isActive: false)
        model.activationDidChange(isActive: true)
        stale.save()
        precondition(model.editor == nil && !host.occupied && source.edits.count == 3)
    }

    private static func waitUntil(_ condition: () -> Bool) async {
        for _ in 0..<512 {
            if condition() { return }
            await Task.yield()
        }
        preconditionFailure("未按预期调用日历替身")
    }
}
