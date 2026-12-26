import Combine
import EventKit
import SwiftUI
#if canImport(NotchBaseSDK)
import NotchBaseSDK
#endif

/// 单次日程的引用，供内存中的月历快照定位系统日历记录。
struct CalendarReference: Equatable, Sendable {
    let id: String
    let calendarID: String
    let start: Date
    let end: Date
    let modified: Date?
}

struct CalendarEntry: Equatable, Sendable {
    let start: Date
    let end: Date
    let allDay: Bool
    let title: String
    var reference: CalendarReference?

    static func ordered(_ entries: [Self], in day: DateInterval) -> [Self] {
        entries.filter {
            // EventKit 的结束日期不包含在内。整点开始的零时长日程仍属于当天。
            $0.start < day.end && $0.end >= $0.start &&
                ($0.end > day.start || $0.start == day.start)
        }.sorted {
            if $0.allDay != $1.allDay { return $0.allDay }
            if $0.start != $1.start { return $0.start < $1.start }
            return $0.end < $1.end
        }
    }

    func time(in day: DateInterval, calendar: Calendar) -> String {
        if allDay { return "全天" }
        func clock(_ date: Date) -> String {
            String(format: "%02d:%02d", calendar.component(.hour, from: date), calendar.component(.minute, from: date))
        }
        if start < day.start { return end >= day.end ? "跨日" : "至 " + clock(end) }
        if end > day.end { return clock(start) + " 起" }
        if end == start { return clock(start) }
        return clock(start) + "–" + (end == day.end ? "24:00" : clock(end))
    }
}

enum CalendarAccess { case undetermined, writeOnly, denied, restricted, full }

protocol CalendarEventSource: Sendable {
    @MainActor var access: CalendarAccess { get }
    func requestAccess() async -> Bool
    func events(in range: DateInterval, includingTitles: Bool) async -> [CalendarEntry]
}

extension Calendar {
    func monthGrid(for date: Date, mondayFirst: Bool) -> [Date] {
        guard let start = dateInterval(of: .month, for: date)?.start else { return [] }
        let lead = (component(.weekday, from: start) - (mondayFirst ? 2 : 1) + 7) % 7
        return (0..<42).compactMap { self.date(byAdding: .day, value: $0 - lead, to: start) }
    }

    /// 选日保留本地钟点。重选原日时也保留夏令时回拨产生的第二个相同钟点。
    func placing(_ time: Date, on day: Date) -> Date {
        if isDate(time, inSameDayAs: day) { return time }
        let clock = dateComponents([.hour, .minute, .second], from: time)
        return nextDate(after: startOfDay(for: day).addingTimeInterval(-1),
                        matching: clock, matchingPolicy: .nextTimePreservingSmallerComponents) ?? day
    }
}

struct CalendarDraft: Equatable, Sendable {
    var title = ""
    var start: Date
    var end: Date
    var allDay = false

    static func new(on day: DateInterval, now: Date, calendar: Calendar) -> Self {
        let morning = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: day.start) ?? day.start
        var start = morning
        if now >= day.start && now < day.end {
            let next = floor(now.timeIntervalSince(day.start) / 1800) + 1
            start = min(day.end.addingTimeInterval(-60), day.start.addingTimeInterval(next * 1800))
        }
        return Self(start: start, end: start.addingTimeInterval(1800))
    }

    /// 调整开始时间时尽量保留原时长。全天日程按自然日平移。
    mutating func moveStart(to date: Date, in calendar: Calendar) {
        if allDay {
            let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: start),
                                                to: calendar.startOfDay(for: end)).day ?? 0
            end = calendar.date(byAdding: .day, value: max(0, days), to: date) ?? date
        } else if end > start {
            end = date.addingTimeInterval(end.timeIntervalSince(start))
        }
        start = date
    }

    /// 全天按首尾日期计数，定时日程显示真实时长（包括跨时区偏移的那一小时）。
    func durationLabel(in calendar: Calendar) -> String? {
        if allDay {
            let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: start),
                                                to: calendar.startOfDay(for: end)).day ?? -1
            return days < 0 ? nil : "共 \(days + 1) 天"
        }
        guard end > start else { return nil }
        let minutes = Int(end.timeIntervalSince(start) / 60)
        if minutes == 0 { return "不到 1 分钟" }
        if minutes < 60 { return "\(minutes) 分钟" }
        let rest = minutes % 60
        return "\(minutes / 60) 小时" + (rest == 0 ? "" : " \(rest) 分钟")
    }

    /// 编辑器中的全天结束日包含在内，写入时换成次日零点，兼容 23/25 小时的日期。
    func normalized(in calendar: Calendar) -> Self? {
        var value = self
        guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        if allDay {
            value.start = calendar.startOfDay(for: start)
            guard let exclusive = calendar.dateInterval(of: .day, for: end)?.end else { return nil }
            value.end = exclusive
        }
        return value.end > value.start ? value : nil
    }
}

struct CalendarDetail: Equatable, Sendable {
    let calendarID: String
    let name: String
    let draft: CalendarDraft
    let restriction: String?
}

enum CalendarIssue: String, Error {
    case unavailable = "请允许完整访问日历，然后重新连接。"
    case noCalendar = "请在系统日历中选择可编辑的默认日历。"
    case changed = "日程或日历已更改，请重新打开这条日程并核对。"
    case readOnly = "请在系统日历中管理这条日程。"
}

protocol CalendarManaging: CalendarEventSource {
    func detail(for reference: CalendarReference?, initial: CalendarDraft) async throws -> CalendarDetail
    /// 仅在已确认删除时传入 nil，且必须带有原始日程。
    func apply(_ draft: CalendarDraft?, replacing reference: CalendarReference?, in calendarID: String) async throws
}

/// 只有显式连接才创建实例。所有 EventKit 对象及写入操作留在同一个 actor。
private actor SystemCalendarSource: CalendarManaging {
    private let store = EKEventStore()

    @MainActor var access: CalendarAccess {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess: .full
        case .notDetermined: .undetermined
        case .writeOnly: .writeOnly
        case .restricted: .restricted
        default: .denied
        }
    }

    func requestAccess() async -> Bool {
        guard !Task.isCancelled else { return false }
        return await withCheckedContinuation { continuation in
            store.requestFullAccessToEvents { @Sendable granted, _ in continuation.resume(returning: granted) }
        }
    }

    func events(in range: DateInterval, includingTitles: Bool) -> [CalendarEntry] {
        guard !Task.isCancelled else { return [] }
        let predicate = store.predicateForEvents(withStart: range.start, end: range.end, calendars: nil)
        var entries: [CalendarEntry] = []
        store.enumerateEvents(matching: predicate) { event, stop in
            if Task.isCancelled { stop.pointee = true; return }
            guard event.status != .canceled, let start = event.startDate, let end = event.endDate else { return }
            let title = includingTitles
                ? String((event.title ?? "").prefix(120)).trimmingCharacters(in: .whitespacesAndNewlines) : ""
            entries.append(CalendarEntry(start: start, end: end, allDay: event.isAllDay, title: title,
                                         reference: Self.reference(event)))
        }
        return entries
    }

    private static func reference(_ event: EKEvent) -> CalendarReference? {
        guard let id = event.eventIdentifier, let calendar = event.calendar,
              let start = event.startDate, let end = event.endDate else { return nil }
        return CalendarReference(id: id, calendarID: calendar.calendarIdentifier,
                                 start: start, end: end, modified: event.lastModifiedDate)
    }

    private static func restriction(_ event: EKEvent) -> String? {
        guard event.calendar?.allowsContentModifications == true else { return "只读日历" }
        if event.isDetached || event.hasRecurrenceRules { return "重复日程" }
        if event.hasAttendees || event.organizer != nil { return "受邀日程" }
        return nil
    }

    private func checkAccess() throws {
        try Task.checkCancellation()
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else { throw CalendarIssue.unavailable }
    }

    private func current(_ key: CalendarReference) throws -> EKEvent {
        // 按出现时间定位，避免 event(withIdentifier:) 返回重复系列的第一次。
        guard let calendar = store.calendar(withIdentifier: key.calendarID) else { throw CalendarIssue.changed }
        let predicate = store.predicateForEvents(withStart: key.start.addingTimeInterval(-1), end: key.start.addingTimeInterval(1),
                                                 calendars: [calendar])
        guard let event = store.events(matching: predicate).first(where: {
            $0.status != .canceled && Self.reference($0) == key
        }) else { throw CalendarIssue.changed }
        return event
    }

    func detail(for reference: CalendarReference?, initial: CalendarDraft) throws -> CalendarDetail {
        try checkAccess()
        if let reference {
            let event = try current(reference)
            let draft = CalendarDraft(title: event.title ?? "", start: reference.start, end: reference.end,
                                      allDay: event.isAllDay)
            return CalendarDetail(calendarID: reference.calendarID, name: event.calendar.title,
                                  draft: draft, restriction: Self.restriction(event))
        }
        guard let calendar = store.defaultCalendarForNewEvents, calendar.allowsContentModifications else {
            throw CalendarIssue.noCalendar
        }
        return CalendarDetail(calendarID: calendar.calendarIdentifier, name: calendar.title, draft: initial, restriction: nil)
    }

    func apply(_ draft: CalendarDraft?, replacing reference: CalendarReference?, in calendarID: String) throws {
        try checkAccess()
        store.reset()
        let event: EKEvent
        if let reference {
            guard reference.calendarID == calendarID else { throw CalendarIssue.changed }
            event = try current(reference)
            guard Self.restriction(event) == nil else { throw CalendarIssue.readOnly }
        } else {
            guard draft != nil, let calendar = store.defaultCalendarForNewEvents,
                  calendar.calendarIdentifier == calendarID, calendar.allowsContentModifications else {
                throw CalendarIssue.changed
            }
            event = EKEvent(eventStore: store)
            event.calendar = calendar
        }
        try checkAccess()
        do {
            if let draft {
                event.title = draft.title
                event.isAllDay = draft.allDay
                event.startDate = draft.start
                event.endDate = draft.end
                try store.save(event, span: .thisEvent, commit: true)
            } else {
                try store.remove(event, span: .thisEvent, commit: true)
            }
        } catch {
            store.reset()
            throw error
        }
    }
}

/// 日程只保存一次，日期索引只存位置。跨日按当地自然日展开，结束于零点时不多占一天。
private struct EventMonthSnapshot: Sendable {
    let range: DateInterval
    let entries: [CalendarEntry]
    let days: [Date: [Int]]

    static func read(_ range: DateInterval, calendar: Calendar, titles: Bool,
                     source: any CalendarEventSource) async -> Self? {
        guard !Task.isCancelled else { return nil }
        let result = await source.events(in: range, includingTitles: titles)
        guard !Task.isCancelled else { return nil }
        let ordered = CalendarEntry.ordered(result, in: range)
        var days: [Date: [Int]] = [:]
        for (index, event) in ordered.enumerated() {
            guard !Task.isCancelled else { return nil }
            var day = calendar.startOfDay(for: max(range.start, event.start))
            let end = min(range.end, event.end)
            repeat {
                days[day, default: []].append(index)
                guard let next = calendar.dateInterval(of: .day, for: day)?.end, next > day else { break }
                day = next
            } while day < end
        }
        let entries = titles ? ordered : ordered.map {
            CalendarEntry(start: $0.start, end: $0.end, allDay: $0.allDay, title: "", reference: $0.reference)
        }
        return Self(range: range, entries: entries, days: days)
    }

    func events(on day: Date) -> [CalendarEntry] {
        days[day, default: []].map { entries[$0] }
    }
}

@MainActor
final class CalendarModule: ModuleWithTemporaryWork, ConfigurableModule, AdaptiveCardModule, HostedModule, ModuleActionProviding, ObservableObject {
    let id = "dev.notchbase.calendar"
    let title = "日历日程"
    let icon = "calendar"
    let summary = "查看月历，连接系统日历后添加和编辑日程"
    let isEnabledByDefault = false

    struct Options: Codable, Equatable {
        var mondayFirst = true
        var showsTitles = true
        var weekdays: [String] {
            mondayFirst ? ["一", "二", "三", "四", "五", "六", "日"] : ["日", "一", "二", "三", "四", "五", "六"]
        }
    }

    enum Connection: Equatable {
        case offline, requesting, connected, blocked(CalendarAccess)
    }

    private let preferences: ModuleSettingsStore<Options>
    private let makeSource: @MainActor () -> any CalendarEventSource
    private let now: @MainActor () -> Date
    private let timeZone: @MainActor () -> TimeZone
    private weak var host: (any ModuleHost)?
    private var active = false
    private var visible = false
    private var source: (any CalendarEventSource)?
    private var observers: Set<AnyCancellable> = []
    private var storeObserver: AnyCancellable?
    private static let idleLimit: TimeInterval = 15 * 60
    private static let cacheLimit = 4096
    private var months: [EventMonthSnapshot] = []
    private var fetching: DateInterval?
    private var hiddenAt: Date?
    private var expiry: Task<Void, Never>?
    private var monthAnchor = 1
    private var requested: CalendarReference?
    private(set) var editor: CalendarEdit?
    @Published private(set) var notice: String?
    var editorCloseWarning: String? { editor?.warning }
    var disableWarning: String? { editorCloseWarning }
    var quitWarning: String? { editorCloseWarning }

    @Published var options: Options {
        didSet {
            guard options != oldValue else { return }
            preferences.save(options)
            if options.showsTitles != oldValue.showsTitles { reload() }
        }
    }
    @Published private(set) var today: Date
    @Published private(set) var selection: Date
    @Published private(set) var connection: Connection = .offline
    @Published private(set) var entries: [CalendarEntry] = []
    @Published private(set) var page = 0
    @Published private(set) var query: Task<Void, Never>?
    private(set) var request: Task<Void, Never>?
    private(set) var calendar: Calendar

    init(defaults: UserDefaults = .standard,
         now: @escaping @MainActor () -> Date = { Date() },
         timeZone: @escaping @MainActor () -> TimeZone = { .current },
         makeSource: @escaping @MainActor () -> any CalendarEventSource = { SystemCalendarSource() }) {
        let settings = ModuleSettingsStore("calendar", initial: Options(), defaults: defaults)
        preferences = settings
        options = settings.load()
        self.makeSource = makeSource
        self.now = now
        self.timeZone = timeZone
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone()
        self.calendar = calendar
        let date = calendar.startOfDay(for: now())
        selection = date
        today = date
        monthAnchor = calendar.component(.day, from: date)
    }

    func connect(to host: any ModuleHost) { self.host = host }
    @Published private(set) var sideBySide = false
    func layoutDidChange(_ allocation: ModuleAllocation) {
        guard allocation.space.surface == .card else { return }
        let wide = allocation.size.width >= 540
        if sideBySide != wide { sideBySide = wide }
    }

    func makeCompactLeadingView() -> AnyView? {
        AnyView(CompactSummary(model: self, title: "今天") { model in
            let parts = model.calendar.dateComponents([.month, .day], from: model.today)
            return "\(parts.month ?? 0)/\(parts.day ?? 0)"
        })
    }
    func makeExpandedView() -> AnyView { AnyView(CalendarCard(model: self)) }
    func makeSettingsView() -> AnyView { AnyView(CalendarSettings(model: self)) }
    func restoreDefaults() {
        // 恢复默认值会开启标题显示，须先断开，避免意外显露日程。
        disconnectEvents()
        guard source == nil else { return }
        options = preferences.initial
    }

    func activationDidChange(isActive: Bool) {
        active = isActive
        if !isActive {
            if let editor { endEdit(editor) }
            panelVisibilityDidChange(isVisible: false)
            disconnectEvents()
            if selection != today { select(today) }
        }
    }

    func panelVisibilityDidChange(isVisible: Bool) {
        guard visible != isVisible, active || !isVisible else { return }
        visible = isVisible
        if visible {
            for name in [Notification.Name.NSCalendarDayChanged, .NSSystemTimeZoneDidChange] {
                NotificationCenter.default.publisher(for: name).receive(on: DispatchQueue.main)
                    .sink { [weak self] _ in self?.refreshClock() }.store(in: &observers)
            }
            expiry?.cancel()
            expiry = nil
            if let hiddenAt, now().timeIntervalSince(hiddenAt) >= Self.idleLimit { months.removeAll() }
            hiddenAt = nil
            refreshClock()
        } else {
            observers.removeAll()
            clearQuery()
            expireWhenIdle()
            notice = nil
        }
    }

    var moduleActions: [ModuleAction] {
        var actions = [ModuleAction(id: "today", title: "回到今天", icon: "calendar") { [weak self] in
            guard let self, active else { return }
            selectToday()
            host?.reveal(for: .seconds(4))
        }]
        if source == nil {
            actions.append(ModuleAction(id: "connect", title: "连接系统日历…", icon: "calendar.badge.plus") { [weak self] in
                guard let self, active else { return }
                host?.reveal(for: .seconds(5))
                connectEvents()
            })
        } else {
            if connection == .connected {
                actions.append(ModuleAction(id: "new", title: "新建日程…", icon: "plus") { [weak self] in
                    self?.openEditor(nil)
                })
                if let requested {
                    actions.append(ModuleAction(id: "detail", title: "日程详情…", icon: "calendar") { [weak self] in
                        self?.openEditor(requested)
                    })
                }
            }
            actions.append(ModuleAction(id: "disconnect", title: "断开系统日历", icon: "calendar.badge.minus") { [weak self] in
                self?.disconnectEvents()
            })
        }
        return actions
    }

    /// 沿用宿主的同步操作授权，列表快照和快捷菜单都不携带日程正文。
    func showDetail(_ entry: CalendarEntry, perform: (String) -> Bool) {
        guard let key = entry.reference, entries.contains(entry) else { return }
        requested = key
        defer { requested = nil }
        if !perform("detail") { notice = "暂时无法打开日程，请重试" }
    }

    private func openEditor(_ reference: CalendarReference?) {
        guard active, connection == .connected, let source = source as? any CalendarManaging,
              let host, let day = selectedDay else { return }
        guard source.access == .full else { finishRequest(granted: false); return }
        let session = CalendarEdit(owner: self, source: source, reference: reference,
                                   calendar: calendar, day: day, now: now())
        guard host.presentEditor(title: reference == nil ? "新建" : "详情",
                                 content: AnyView(CalendarEditor(session: session))) else {
            notice = "请先完成当前编辑"
            host.reveal(for: .seconds(3))
            return
        }
        notice = nil
        editor = session
        session.load()
    }

    fileprivate func endEdit(_ session: CalendarEdit, updated: Date? = nil, dismiss: Bool = true) {
        guard editor === session else { return }
        session.task?.cancel()
        editor = nil
        notice = nil
        if dismiss { host?.dismissEditor() }
        if let updated, active {
            months.removeAll()
            clearQuery(keepingLayout: visible)
            select(updated)
            host?.reveal(for: .seconds(4))
        }
    }

    // 翻月保留原选日期。1 月 31 日经过二月后，三月仍然选中 31 日。
    func moveMonth(_ offset: Int) {
        guard let start = calendar.dateInterval(of: .month, for: selection)?.start,
              let next = calendar.date(byAdding: .month, value: offset, to: start),
              let range = calendar.range(of: .day, in: .month, for: next),
              let date = calendar.date(byAdding: .day, value: min(monthAnchor, range.count) - 1, to: next) else { return }
        selection = calendar.startOfDay(for: date)
        showSelection()
    }

    func select(_ date: Date) {
        selection = calendar.startOfDay(for: date)
        monthAnchor = calendar.component(.day, from: selection)
        showSelection()
    }

    func selectToday() { refreshClock(returnToToday: true) }

    func refreshClock(returnToToday: Bool = false) {
        let follow = returnToToday || selection == today
        let localDate = calendar.dateComponents([.year, .month, .day], from: selection)
        let zone = timeZone()
        if calendar.timeZone != zone {
            months.removeAll()
            clearQuery(keepingLayout: visible)
            calendar.timeZone = zone
        }
        today = calendar.startOfDay(for: now())
        if follow {
            select(today)
        } else {
            selection = calendar.date(from: localDate) ?? today
            showSelection()
        }
    }

    var monthDays: [Date] {
        calendar.monthGrid(for: selection, mondayFirst: options.mondayFirst)
    }

    // 只显示本月实际占用的周。跨月周保留相邻日期，仍可直接选择。
    func weekCount(in days: [Date]) -> Int {
        guard let last = days.lastIndex(where: { calendar.isDate($0, equalTo: selection, toGranularity: .month) })
        else { return 0 }
        return last / 7 + 1
    }

    var selectedDay: DateInterval? { calendar.dateInterval(of: .day, for: selection) }
    fileprivate let pageSize = 2
    // 查询中只沿用最近一次排版的行数，旧标题、事件引用和操作立即失效。
    fileprivate private(set) var eventSlots = 1
    var pageCount: Int { (entries.count + pageSize - 1) / pageSize }
    var visibleEvents: ArraySlice<CalendarEntry> { entries.dropFirst(page * pageSize).prefix(pageSize) }
    func movePage(forward: Bool) {
        guard pageCount > 1 else { return }
        page = (page + (forward ? 1 : pageCount - 1)) % pageCount
    }

    func connectEvents() {
        guard active, source == nil else { return }
        let source = makeSource()
        self.source = source
        switch source.access {
        case .full: finishRequest(granted: true)
        case .denied, .restricted: finishRequest(granted: false)
        case .undetermined, .writeOnly:
            connection = .requesting
            request = Task { [weak self] in
                guard !Task.isCancelled else { return }
                let granted = await source.requestAccess()
                guard !Task.isCancelled else { return }
                self?.finishRequest(granted: granted)
            }
        }
    }

    private func finishRequest(granted: Bool) {
        request = nil
        guard let source else { return }
        let access = source.access
        guard granted, access == .full else {
            disconnectEvents()
            connection = .blocked(access)
            return
        }
        connection = .connected
        observeEvents()
        reload()
    }

    func disconnectEvents() {
        if let editor {
            guard !active || editor.warning == nil || source?.access != .full else {
                notice = "请先完成日程编辑"
                host?.reveal(for: .seconds(3))
                return
            }
            endEdit(editor)
        }
        request?.cancel()
        request = nil
        storeObserver = nil
        expiry?.cancel()
        expiry = nil
        hiddenAt = nil
        months.removeAll()
        clearQuery()
        source = nil
        notice = nil
        connection = .offline
    }

    private func observeEvents() {
        let center = NotificationCenter.default
        // 卡片收起时也监听日历变更，作废缓存，等下次展开再读取。
        storeObserver = center.publisher(for: .EKEventStoreChanged)
            .merge(with: center.publisher(for: NSApplication.didBecomeActiveNotification))
            .receive(on: DispatchQueue.main)
            .sink { [weak self] notification in
                guard let self, connection == .connected else { return }
                if source?.access != .full { finishRequest(granted: false) }
                else if notification.name == .EKEventStoreChanged { reload() }
            }
    }

    private func expireWhenIdle() {
        guard !months.isEmpty else { return }
        hiddenAt = now()
        expiry?.cancel()
        expiry = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(Self.idleLimit)) } catch { return }
            self?.months.removeAll()
        }
    }

    private func clearQuery(keepingLayout: Bool = false) {
        query?.cancel()
        fetching = nil
        if !keepingLayout { eventSlots = 1 }
        if query != nil { query = nil }
        if !entries.isEmpty { entries.removeAll() }
        if page != 0 { page = 0 }
    }

    /// 显式刷新、切换标题可见性与系统日历变更都作废旧月份。
    func reload() {
        months.removeAll()
        clearQuery(keepingLayout: visible)
        showSelection()
    }

    private func display(_ month: EventMonthSnapshot) {
        let events = month.events(on: selection)
        eventSlots = min(pageSize, max(1, events.count))
        if page != 0 { page = 0 }
        entries = events
    }

    private func showSelection() {
        guard visible, connection == .connected, let source else { return }
        guard source.access == .full else { finishRequest(granted: false); return }
        guard let month = calendar.dateInterval(of: .month, for: selection), fetching != month else { return }
        if let index = months.lastIndex(where: { $0.range == month }) {
            if query != nil { clearQuery(keepingLayout: true) }
            let hit = months.remove(at: index)
            months.append(hit)
            display(hit)
            return
        }
        clearQuery(keepingLayout: true)
        fetching = month
        let titles = options.showsTitles
        query = Task { [weak self, calendar] in
            guard let snapshot = await EventMonthSnapshot.read(month, calendar: calendar, titles: titles, source: source),
                  !Task.isCancelled, let self, fetching == month else { return }
            guard source.access == .full else { finishRequest(granted: false); return }
            // 按最近访问顺序保留月份。超出容量的单月仅用于本次显示。
            if snapshot.entries.count <= Self.cacheLimit {
                months.append(snapshot)
                while months.count > 12 || months.reduce(0, { $0 + $1.entries.count }) > Self.cacheLimit {
                    months.removeFirst()
                }
            }
            // 同月切日共用一次读取，完成后展示最后选中的日期。
            display(snapshot)
            fetching = nil
            query = nil
        }
    }
}

/// 草稿与日历连接绑定。收起面板时保留草稿，切换编辑窗口后忽略旧回调。
@MainActor
final class CalendarEdit: ObservableObject {
    private weak var owner: CalendarModule?
    private let source: any CalendarManaging
    let reference: CalendarReference?
    let calendar: Calendar
    private let day: DateInterval
    private var original: CalendarDraft?
    private var timed: DateInterval?
    var options: CalendarModule.Options { owner?.options ?? .init() }
    var today: Date { owner?.today ?? Date() }
    @Published var draft: CalendarDraft
    @Published private(set) var detail: CalendarDetail?
    @Published private(set) var failure: String?
    @Published private(set) var task: Task<Void, Never>?

    init(owner: CalendarModule, source: any CalendarManaging, reference: CalendarReference?,
         calendar: Calendar, day: DateInterval, now: Date) {
        self.owner = owner
        self.source = source
        self.reference = reference
        self.calendar = calendar
        self.day = day
        draft = .new(on: day, now: now, calendar: calendar)
    }

    var changed: Bool { original != nil && draft != original }
    var warning: String? {
        if detail != nil && task != nil { return "正在更新系统日历，请稍候。" }
        return changed ? "日程有未保存的更改。" : nil
    }
    var canSave: Bool { changed && detail?.restriction == nil && draft.normalized(in: calendar) != nil }

    /// 全天编辑使用含尾日的日期区间。切回定时时优先还原原钟点，不把午夜多算一天。
    func setAllDay(_ enabled: Bool) {
        guard enabled != draft.allDay else { return }
        var value = draft
        if enabled {
            timed = value.end > value.start ? DateInterval(start: value.start, end: value.end) : nil
            if timed != nil && value.end == calendar.startOfDay(for: value.end) {
                value.end = value.end.addingTimeInterval(-1)
            }
            value.start = calendar.startOfDay(for: value.start)
            value.end = calendar.startOfDay(for: value.end)
        } else if let timed {
            value.start = calendar.placing(timed.start, on: value.start)
            if timed.end == calendar.startOfDay(for: timed.end) {
                value.end = calendar.dateInterval(of: .day, for: value.end)?.end ?? value.end
            } else {
                value.end = calendar.placing(timed.end, on: value.end)
            }
        } else {
            value.start = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: value.start) ?? value.start
            value.end = calendar.placing(value.start.addingTimeInterval(1800), on: value.end)
        }
        value.allDay = enabled
        draft = value
    }

    fileprivate func load() {
        task = Task { [weak self] in
            guard let self, owner?.editor === self else { return }
            defer { task = nil }
            do {
                let data = try await source.detail(for: reference, initial: draft)
                guard !Task.isCancelled, owner?.editor === self else { return }
                guard source.access == .full else { throw CalendarIssue.unavailable }
                var initial = data.draft
                if initial.allDay && initial.end > initial.start {
                    initial.end = calendar.startOfDay(for: initial.end.addingTimeInterval(-1))
                }
                draft = initial
                original = initial
                detail = data
            } catch { failure = (error as? CalendarIssue)?.rawValue ?? "无法读取日程，请重新打开。" }
        }
    }

    func save() {
        guard canSave, let value = draft.normalized(in: calendar) else { return }
        commit(value)
    }

    func confirmDeletion() {
        guard reference != nil else { return }
        commit(nil)
    }

    private func commit(_ value: CalendarDraft?) {
        guard owner?.editor === self, task == nil, let detail, detail.restriction == nil else { return }
        failure = nil
        task = Task { [weak self] in
            guard let self, !Task.isCancelled, owner?.editor === self else { return }
            defer { task = nil }
            do {
                guard source.access == .full else { throw CalendarIssue.unavailable }
                try await source.apply(value, replacing: reference, in: detail.calendarID)
                guard !Task.isCancelled else { return }
                owner?.endEdit(self, updated: value?.start ?? day.start)
            } catch {
                failure = (error as? CalendarIssue)?.rawValue ?? "日程更新失败，请检查日历权限后重试。"
            }
        }
    }

    func close(dismiss: Bool = true) { owner?.endEdit(self, dismiss: dismiss) }
}

private struct CalendarCard: View {
    @ObservedObject var model: CalendarModule
    @Environment(ModuleAction.perform) private var perform
    @Environment(\.islandMotion) private var motion

    @State private var hoveredDate: Date?

    var body: some View {
        let calendar = model.calendar
        let year = calendar.component(.year, from: model.selection)
        let month = calendar.component(.month, from: model.selection)
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                Text(verbatim: "\(year) 年 \(month) 月")
                    .font(.system(size: 17, weight: .semibold, design: .rounded))
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                IconButton(systemName: "chevron.left", accessibilityLabel: "上个月") { model.moveMonth(-1) }
                NotchButton(title: "今天") { model.selectToday() }
                IconButton(systemName: "chevron.right", accessibilityLabel: "下个月") { model.moveMonth(1) }
                if model.connection == .connected {
                    Menu {
                        Toggle("显示日程标题", isOn: $model.options.showsTitles)
                        Divider()
                        Button("断开系统日历", action: model.disconnectEvents)
                    } label: {
                        Image(systemName: "ellipsis").font(.system(size: 13, weight: .medium))
                            .frame(width: 24, height: 24).background(.white.opacity(0.07), in: Circle())
                    }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width: 24, height: 24)
                    .accessibilityLabel("日程选项").help("显示标题或断开系统日历")
                }
            }
            let columns = model.sideBySide
                ? AnyLayout(HStackLayout(alignment: .top, spacing: 12))
                : AnyLayout(VStackLayout(spacing: 6))
            columns {
                monthGrid
                if !model.sideBySide { Color.white.opacity(0.10).frame(height: 1) }
                eventFooter
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.72))
                    .frame(maxWidth: .infinity, minHeight: 26, alignment: .leading)
                    .padding(model.sideBySide ? 8 : 0)
                    .background(.white.opacity(model.sideBySide ? 0.045 : 0), in: RoundedRectangle(cornerRadius: 10))
            }
            if let notice = model.notice {
                Text(notice).font(.caption).foregroundStyle(.orange)
            }
        }
        .foregroundStyle(.white)
    }

    private var monthGrid: some View {
        let calendar = model.calendar
        let days = model.monthDays
        return VStack(spacing: 1) {
            HStack(spacing: 0) {
                ForEach(model.options.weekdays, id: \.self) { name in
                    Text(name)
                        .foregroundStyle((name == "日" || name == "六") ? Color.mint.opacity(0.8) : .white.opacity(0.64))
                        .font(.system(size: 11, weight: .medium))
                        .frame(maxWidth: .infinity, minHeight: 18)
                }
            }
            .accessibilityHidden(true)
            ForEach(0..<model.weekCount(in: days), id: \.self) { row in
                HStack(spacing: 0) {
                    ForEach(days.dropFirst(row * 7).prefix(7), id: \.self) { date in
                        let selected = calendar.isDate(date, inSameDayAs: model.selection)
                        let today = calendar.isDate(date, inSameDayAs: model.today)
                        let inMonth = calendar.isDate(date, equalTo: model.selection, toGranularity: .month)
                        Button {
                            if !selected { model.select(date) }
                        } label: {
                            Text(String(calendar.component(.day, from: date)))
                                .font(.system(size: 14, weight: .semibold, design: .rounded))
                                .foregroundStyle(selected ? .black : today ? .mint : Color.white.opacity(inMonth ? 0.96 : 0.45))
                                .frame(width: 27, height: 27)
                                .background(selected ? Color.mint : .white.opacity(hoveredDate == date ? 0.13 : 0), in: Circle())
                                .overlay(Circle().strokeBorder(today && !selected ? Color.mint : .clear))
                                .animation(motion.press, value: selected)
                                .frame(maxWidth: .infinity)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .onHover { inside in
                            if inside { hoveredDate = date }
                            else if hoveredDate == date { hoveredDate = nil }
                        }
                        .accessibilityLabel(dateLabel(date, calendar: calendar, today: today))
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
            }
        }
        .id(days.first)
        .transition(motion.pageTransition)
        .animation(motion.page, value: days.first)
    }

    private func dateLabel(_ date: Date, calendar: Calendar, today: Bool) -> String {
        let weekday = ["日", "一", "二", "三", "四", "五", "六"][calendar.component(.weekday, from: date) - 1]
        let prefix = today ? "今天，" : ""
        return "\(prefix)\(calendar.component(.year, from: date)) 年 \(calendar.component(.month, from: date)) 月 \(calendar.component(.day, from: date)) 日，星期\(weekday)"
    }

    private var selectedDate: some View {
        ViewThatFits(in: .horizontal) {
            Text(model.selection, format: .dateTime.month().day().weekday(.abbreviated))
            Text(model.selection, format: .dateTime.month(.defaultDigits).day())
        }
        .font(.system(size: 13, weight: .semibold))
        .lineLimit(1).minimumScaleFactor(0.85)
        .foregroundStyle(.white)
        .environment(\.timeZone, model.calendar.timeZone)
    }

    @ViewBuilder private var eventFooter: some View {
        switch model.connection {
        case .offline:
            let connect = NotchButton(title: "连接系统日历…") { model.connectEvents() }
                .fixedSize().help("连接后可查看和管理所选日期的日程")
            if model.sideBySide {
                VStack(spacing: 10) {
                    selectedDate
                    Text("查看和管理日程需要完整日历访问权限")
                        .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                    connect
                }
                .frame(maxWidth: .infinity, minHeight: 134)
            } else {
                HStack {
                    Text("管理日程需要完整日历访问权限")
                    Spacer(minLength: 0)
                    connect
                }
            }
        case .requesting:
            HStack {
                Text("正在等待日历授权…")
                Spacer()
                NotchButton(title: "取消连接") { model.disconnectEvents() }
            }
        case .blocked(let access):
            HStack {
                Text(blockedMessage(access)).fixedSize(horizontal: false, vertical: true)
                Spacer()
                if access != .restricted { NotchButton(title: "重试") { model.connectEvents() } }
                IconButton(systemName: "xmark", accessibilityLabel: "返回月历", action: model.disconnectEvents)
            }
        case .connected:
            VStack(spacing: 6) {
                HStack(spacing: 8) {
                    selectedDate
                    Spacer(minLength: 0)
                    if model.pageCount > 1 {
                        CardPageControls(subject: "日程", page: model.page, count: model.pageCount, turn: model.movePage)
                            .font(.system(size: 12, weight: .medium))
                    }
                    Button { _ = perform("new") } label: {
                        Label("新建", systemImage: "plus")
                            .font(.system(size: 12, weight: .semibold))
                            .padding(.horizontal, 12).frame(height: 28)
                            .foregroundStyle(.mint)
                            .background(.mint.opacity(0.13), in: Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(IslandPressStyle())
                    .fixedSize()
                    .accessibilityLabel("在所选日期新建日程")
                    .help("在所选日期新建日程")
                }
                CardPageRows(slots: model.eventSlots, gap: 4) {
                    if model.query != nil {
                        PendingDay().id(model.selection)
                    } else if model.entries.isEmpty {
                        Text("这一天没有日程").frame(maxWidth: .infinity, alignment: .leading).frame(height: 32)
                    } else if let day = model.selectedDay {
                        ForEach(Array(model.visibleEvents.enumerated()), id: \.offset) { _, entry in
                            eventRow(entry, day: day)
                        }
                    }
                }
                .transaction { $0.animation = nil }
            }
        }
    }

    /// 查询超过 180 毫秒时显示提示，切换日期或离开卡片时取消。
    private struct PendingDay: View {
        @State private var waiting = false
        var body: some View {
            Color.clear.frame(height: 32)
                .overlay(alignment: .leading) {
                    if waiting { Text("正在读取日程…") }
                }
                .task {
                    do { try await Task.sleep(for: .milliseconds(180)) } catch { return }
                    waiting = true
                }
        }
    }

    private func eventRow(_ entry: CalendarEntry, day: DateInterval) -> some View {
        Button { model.showDetail(entry, perform: perform) } label: {
            HStack(spacing: 9) {
                Text(entry.time(in: day, calendar: model.calendar))
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .monospacedDigit().foregroundStyle(.mint)
                    .frame(width: 78, alignment: .leading)
                Text(model.options.showsTitles ? (entry.title.isEmpty ? "无标题日程" : entry.title) : "已有安排")
                    .font(.system(size: 13, weight: .medium)).foregroundStyle(.white)
                    .lineLimit(1).privacySensitive()
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.white.opacity(0.56)).accessibilityHidden(true)
            }
            .padding(.horizontal, 10)
            .frame(height: 32)
            .background(.white.opacity(0.065), in: RoundedRectangle(cornerRadius: 9))
            .contentShape(Rectangle())
        }
        .buttonStyle(IslandPressStyle())
        .help("查看日程详情")
    }

    private func blockedMessage(_ access: CalendarAccess) -> String {
        switch access {
        case .denied, .writeOnly: "请在「系统设置 → 隐私与安全性 → 日历」中允许完整访问"
        case .restricted: "此设备已限制日历访问"
        default: "未连接日历，请稍后重试"
        }
    }
}

private struct CalendarSettings: View {
    @ObservedObject var model: CalendarModule

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            PreferenceGroup("月历") {
                PreferenceRow { PreferenceToggle("每周从星期一开始", isOn: $model.options.mondayFirst) }
                Divider()
                PreferenceRow { PreferenceToggle("显示日程标题", isOn: $model.options.showsTitles) }
            }
            Text("关闭后，面板用「已有安排」代替标题。打开日程详情可查看完整标题。")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}
