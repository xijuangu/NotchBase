import Combine
import EventKit
import SwiftUI

struct CalendarEntry: Equatable, Sendable {
    let start: Date
    let end: Date
    let allDay: Bool
    let title: String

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
    func events(in day: DateInterval, includingTitles: Bool) async -> [CalendarEntry]
}

/// 只有显式连接才创建实例。EventKit 对象留在这里，主线程只接收当天的显示字段。
private actor SystemCalendarSource: CalendarEventSource {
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

    func events(in day: DateInterval, includingTitles: Bool) -> [CalendarEntry] {
        guard !Task.isCancelled else { return [] }
        let predicate = store.predicateForEvents(withStart: day.start, end: day.end, calendars: nil)
        var entries: [CalendarEntry] = []
        store.enumerateEvents(matching: predicate) { event, stop in
            if Task.isCancelled { stop.pointee = true; return }
            guard event.status != .canceled, let start = event.startDate, let end = event.endDate else { return }
            let title = includingTitles
                ? String((event.title ?? "").prefix(120)).trimmingCharacters(in: .whitespacesAndNewlines) : ""
            entries.append(CalendarEntry(start: start, end: end, allDay: event.isAllDay, title: title))
        }
        return entries
    }
}

@MainActor
final class CalendarModule: ConfigurableModule, HostedModule, ModuleActionProviding, ObservableObject {
    let id = "calendar"
    let title = "日历日程"
    let icon = "calendar"
    let summary = "浏览月历，按需连接系统日历查看当天安排"
    let isEnabledByDefault = false

    struct Options: Codable, Equatable {
        var mondayFirst = true
        var showsTitles = true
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
    private var monthAnchor = 1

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
        let settings = ModuleSettingsStore(id, initial: Options(), defaults: defaults)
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
    func makeExpandedView() -> AnyView { AnyView(CalendarCard(model: self)) }
    func makeSettingsView() -> AnyView { AnyView(CalendarSettings(model: self)) }
    func restoreDefaults() {
        // 恢复默认值会开启标题显示，须先断开，避免意外显露日程。
        disconnectEvents()
        options = preferences.initial
    }

    func activationDidChange(isActive: Bool) {
        active = isActive
        if !isActive {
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
            observeEvents()
            refreshClock()
        } else {
            observers.removeAll()
            storeObserver = nil
            clearQuery()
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
            actions.append(ModuleAction(id: "disconnect", title: "断开系统日历", icon: "calendar.badge.minus") { [weak self] in
                self?.disconnectEvents()
            })
        }
        return actions
    }

    // 翻月保留原选日期。1 月 31 日经过二月后，三月仍然选中 31 日。
    func moveMonth(_ offset: Int) {
        guard let start = calendar.dateInterval(of: .month, for: selection)?.start,
              let next = calendar.date(byAdding: .month, value: offset, to: start),
              let range = calendar.range(of: .day, in: .month, for: next),
              let date = calendar.date(byAdding: .day, value: min(monthAnchor, range.count) - 1, to: next) else { return }
        selection = calendar.startOfDay(for: date)
        reload()
    }

    func select(_ date: Date) {
        selection = calendar.startOfDay(for: date)
        monthAnchor = calendar.component(.day, from: selection)
        reload()
    }

    func selectToday() { refreshClock(returnToToday: true) }

    func refreshClock(returnToToday: Bool = false) {
        let follow = returnToToday || selection == today
        let localDate = calendar.dateComponents([.year, .month, .day], from: selection)
        calendar.timeZone = timeZone()
        today = calendar.startOfDay(for: now())
        if follow {
            select(today)
        } else {
            selection = calendar.date(from: localDate) ?? today
            reload()
        }
    }

    var monthDays: [Date] {
        guard let start = calendar.dateInterval(of: .month, for: selection)?.start else { return [] }
        let lead = (calendar.component(.weekday, from: start) - (options.mondayFirst ? 2 : 1) + 7) % 7
        return (0..<42).compactMap { calendar.date(byAdding: .day, value: $0 - lead, to: start) }
    }

    // 只显示本月实际占用的周。跨月周保留相邻日期，仍可直接选择。
    func weekCount(in days: [Date]) -> Int {
        guard let last = days.lastIndex(where: { calendar.isDate($0, equalTo: selection, toGranularity: .month) })
        else { return 0 }
        return last / 7 + 1
    }

    var selectedDay: DateInterval? { calendar.dateInterval(of: .day, for: selection) }
    var pageCount: Int { (entries.count + 1) / 2 }
    var visibleEvents: ArraySlice<CalendarEntry> { entries.dropFirst(page * 2).prefix(2) }
    func nextPage() { if pageCount > 1 { page = (page + 1) % pageCount } }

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
        request?.cancel()
        request = nil
        storeObserver = nil
        clearQuery()
        source = nil
        connection = .offline
    }

    private func observeEvents() {
        guard visible, connection == .connected else { return }
        let center = NotificationCenter.default
        storeObserver = center.publisher(for: .EKEventStoreChanged)
            .merge(with: center.publisher(for: NSApplication.didBecomeActiveNotification))
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.reload() }
    }

    private func clearQuery() {
        query?.cancel()
        if query != nil { query = nil }
        if !entries.isEmpty { entries.removeAll() }
        if page != 0 { page = 0 }
    }

    func reload() {
        guard visible, connection == .connected, let source else { return }
        clearQuery()
        guard source.access == .full else { finishRequest(granted: false); return }
        guard let day = selectedDay else { return }
        let titles = options.showsTitles
        query = Task { [weak self] in
            guard !Task.isCancelled else { return }
            let events = await source.events(in: day, includingTitles: titles)
            // 调用方可以在授权、查询过程中切日、收起或断开。即便底层不可取消也不回填旧数据。
            guard !Task.isCancelled, let self else { return }
            guard source.access == .full else { finishRequest(granted: false); return }
            let ordered = CalendarEntry.ordered(events, in: day)
            entries = titles ? ordered : ordered.map {
                CalendarEntry(start: $0.start, end: $0.end, allDay: $0.allDay, title: "")
            }
            query = nil
        }
    }
}


private struct CalendarCard: View {
    @ObservedObject var model: CalendarModule
    @Environment(\.islandMotion) private var motion

    private var weekdays: [String] {
        model.options.mondayFirst ? ["一", "二", "三", "四", "五", "六", "日"] : ["日", "一", "二", "三", "四", "五", "六"]
    }

    var body: some View {
        let calendar = model.calendar
        let year = calendar.component(.year, from: model.selection)
        let month = calendar.component(.month, from: model.selection)
        let days = model.monthDays
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                Text(verbatim: "\(year) 年 \(month) 月")
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                IconButton(systemName: "chevron.left", accessibilityLabel: "上个月") { model.moveMonth(-1) }
                NotchButton(title: "今天") { model.selectToday() }
                IconButton(systemName: "chevron.right", accessibilityLabel: "下个月") { model.moveMonth(1) }
            }
            VStack(spacing: 1) {
                HStack(spacing: 0) {
                    ForEach(weekdays, id: \.self) { name in
                        Text(name)
                            .foregroundStyle((name == "日" || name == "六") ? Color.mint.opacity(0.8) : .white.opacity(0.64))
                            .font(.system(size: 10, weight: .medium))
                            .frame(maxWidth: .infinity, minHeight: 17)
                    }
                }
                .accessibilityHidden(true)
                ForEach(0..<model.weekCount(in: days), id: \.self) { row in
                    HStack(spacing: 0) {
                        ForEach(days.dropFirst(row * 7).prefix(7), id: \.self) { date in
                            let selected = calendar.isDate(date, inSameDayAs: model.selection)
                            let today = calendar.isDate(date, inSameDayAs: model.today)
                            let inMonth = calendar.isDate(date, equalTo: model.selection, toGranularity: .month)
                            Button { model.select(date) } label: {
                                Text(String(calendar.component(.day, from: date)))
                                    .font(.system(size: 12, weight: selected || today ? .bold : .medium, design: .rounded))
                                    .foregroundStyle(selected ? .black : today ? .mint : Color.white.opacity(inMonth ? 0.92 : 0.34))
                                    .frame(width: 26, height: 22)
                                    .background(Capsule().fill(selected ? Color.mint : .clear))
                                    .overlay(Capsule().strokeBorder(today && !selected ? Color.mint : .clear))
                                    .frame(maxWidth: .infinity)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(IslandPressStyle())
                            .accessibilityLabel(dateLabel(date, calendar: calendar, today: today))
                            .accessibilityAddTraits(selected ? .isSelected : [])
                        }
                    }
                }
            }
            .id(days.first)
            .transition(motion.pageTransition)
            .animation(motion.feedback, value: model.selection)
            Divider().overlay(Color.white.opacity(0.10))
            eventFooter
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.72))
                .frame(maxWidth: .infinity, minHeight: 26, alignment: .leading)
        }
        .foregroundStyle(.white)
        .animation(motion.page, value: days.first)
    }

    private func dateLabel(_ date: Date, calendar: Calendar, today: Bool) -> String {
        let weekday = ["日", "一", "二", "三", "四", "五", "六"][calendar.component(.weekday, from: date) - 1]
        let prefix = today ? "今天，" : ""
        return "\(prefix)\(calendar.component(.year, from: date)) 年 \(calendar.component(.month, from: date)) 月 \(calendar.component(.day, from: date)) 日，星期\(weekday)"
    }

    @ViewBuilder private var eventFooter: some View {
        switch model.connection {
        case .offline:
            HStack {
                Text("日程可选，连接需完整访问")
                Spacer()
                NotchButton(title: "连接日程…") { model.connectEvents() }
                    .help("仅读取所选日期，不修改日历")
            }
        case .requesting:
            HStack {
                Text("等待日历授权…")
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
            HStack(spacing: 6) {
                if model.query != nil {
                    Text("正在读取当天日程…")
                } else if model.entries.isEmpty {
                    Text("当天没有日程")
                } else if let day = model.selectedDay {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(model.visibleEvents.enumerated()), id: \.offset) { _, entry in
                            HStack(spacing: 6) {
                                Text(entry.time(in: day, calendar: model.calendar))
                                    .monospacedDigit().foregroundStyle(.mint)
                                    .frame(width: 76, alignment: .leading)
                                Text(model.options.showsTitles ? (entry.title.isEmpty ? "无标题日程" : entry.title) : "已有安排")
                                    .lineLimit(1).privacySensitive()
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
                Spacer(minLength: 0)
                if model.pageCount > 1 {
                    Button("\(model.page + 1)/\(model.pageCount) ›") { model.nextPage() }
                        .buttonStyle(IslandPressStyle())
                        .monospacedDigit()
                        .accessibilityLabel("下一页日程，当前第 \(model.page + 1) 页，共 \(model.pageCount) 页")
                }
                IconButton(systemName: "xmark", accessibilityLabel: "断开系统日历") { model.disconnectEvents() }
            }
        }
    }

    private func blockedMessage(_ access: CalendarAccess) -> String {
        switch access {
        case .denied, .writeOnly: "请在系统设置的「隐私与安全性 → 日历」中允许完整访问"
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
            Text("月历无需授权。连接后仅读取所选日期，不修改日历。收起清空列表，停用或恢复默认设置会断开。")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}
