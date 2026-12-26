import SwiftUI

/// 编辑窗口独立维护浏览月份和起止日期，卡片保留原来的选中日期。
struct CalendarEditor: View {
    @ObservedObject var session: CalendarEdit
    @State private var confirmingDelete = false
    @State private var confirmingDiscard = false
    @State private var openFailed = false
    @State private var choosingEnd = false
    @State private var choosingTime = false
    @State private var browsing: Date?
    @FocusState private var editingTitle: Bool
    @Environment(\.colorScheme) private var scheme

    private var readOnly: Bool { session.detail?.restriction != nil }
    private var accent: Color {
        scheme == .dark ? Color(red: 0.32, green: 0.87, blue: 0.77) : Color(red: 0, green: 0.44, blue: 0.41)
    }

    var body: some View {
        VStack(spacing: 0) {
            if let detail = session.detail {
                heading(detail)
                    .padding(.bottom, 16)
                Divider()
                HStack(spacing: 24) {
                    Group {
                        if choosingTime && !session.draft.allDay {
                            ClockChoices(calendar: session.calendar, end: choosingEnd, accent: accent,
                                         date: endpoint(choosingEnd), done: showMonth)
                        } else {
                            month.disabled(readOnly)
                        }
                    }
                    .padding(12).frame(width: 282, height: 270)
                    .background(accent.opacity(0.055), in: RoundedRectangle(cornerRadius: 16))
                    timeFields
                }
                .padding(.vertical, 14)
                .frame(maxHeight: .infinity)
            } else if let message = session.failure {
                Label(message, systemImage: "exclamationmark.triangle")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ProgressView("正在加载日程…").frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Divider()
            actions.padding(.top, 14)
        }
        .frame(minWidth: 588, idealWidth: 616, minHeight: 398, idealHeight: 406)
        .environment(\.calendar, session.calendar)
        .environment(\.timeZone, session.calendar.timeZone)
        .tint(accent)
        .disabled(session.detail != nil && session.task != nil)
        .onChange(of: session.detail, initial: true) {
            editingTitle = session.detail != nil && session.reference == nil
        }
        .onDisappear { session.close(dismiss: false) }
    }

    private func heading(_ detail: CalendarDetail) -> some View {
        HStack(spacing: 16) {
            Group {
                if readOnly {
                    Text(session.draft.title).textSelection(.enabled).lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .help(session.draft.title)
                } else {
                    TextField("添加日程标题", text: $session.draft.title)
                        .textFieldStyle(.plain).focused($editingTitle)
                        .help(session.draft.title.isEmpty ? "填写日程标题" : session.draft.title)
                }
            }
            .font(.system(size: 23, weight: .semibold))
            .privacySensitive().accessibilityLabel("日程标题")
            HStack(spacing: 6) {
                Image(systemName: "calendar").foregroundStyle(accent)
                Text(detail.name).lineLimit(1).privacySensitive()
            }
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(.secondary)
            .frame(maxWidth: 140, alignment: .trailing)
            .help(detail.name)
        }
        .padding(.horizontal, 4)
    }

    private func endpoint(_ end: Bool) -> Binding<Date> {
        Binding(get: { end ? session.draft.end : session.draft.start }, set: { date in
            if end { session.draft.end = date }
            else { session.draft.moveStart(to: date, in: session.calendar) }
        })
    }

    private func showMonth() {
        choosingTime = false
        browsing = nil
    }

    private func showTime(end: Bool) {
        choosingEnd = end
        choosingTime = true
    }

    private var month: some View {
        let calendar = session.calendar
        let selected = choosingEnd ? session.draft.end : session.draft.start
        return EventMonth(calendar: calendar, options: session.options, today: session.today,
                          first: calendar.startOfDay(for: session.draft.start),
                          last: calendar.startOfDay(for: session.draft.end),
                          selected: selected, accent: accent, browsing: $browsing) { day in
            endpoint(choosingEnd).wrappedValue = calendar.placing(selected, on: day)
            browsing = nil
        }
    }

    private var timeFields: some View {
        VStack(spacing: 16) {
            HStack {
                Label("全天", systemImage: "sun.max")
                    .font(.system(size: 15, weight: .medium))
                Spacer()
                Toggle("全天", isOn: Binding(get: { session.draft.allDay }, set: {
                    showMonth()
                    session.setAllDay($0)
                }))
                    .labelsHidden().toggleStyle(.switch).disabled(readOnly)
            }
            .padding(.horizontal, 6)
            dateRow(end: false)
            dateRow(end: true)
            status
                .frame(maxWidth: .infinity, minHeight: 22, alignment: .leading)
                .padding(.horizontal, 6)
        }
        .frame(maxWidth: .infinity)
    }

    private func dateRow(end: Bool) -> some View {
        let selected = choosingEnd == end
        let label = end ? "结束" : "开始"
        let value = end ? session.draft.end : session.draft.start
        let date = session.calendar.dateComponents([.year, .month, .day, .weekday], from: value)
        let weekday = ["日", "一", "二", "三", "四", "五", "六"][(date.weekday ?? 1) - 1]
        let showYear = !session.calendar.isDate(value, equalTo: session.today, toGranularity: .year)
            || !session.calendar.isDate(session.draft.start, equalTo: session.draft.end, toGranularity: .year)
        let prefix = showYear ? "\(date.year ?? 0) 年 " : ""
        let day = prefix + "\(date.month ?? 1) 月 \(date.day ?? 1) 日"
        return HStack(spacing: 8) {
            Button {
                choosingEnd = end
                showMonth()
            } label: {
                VStack(alignment: .leading, spacing: 7) {
                    Text(end && session.draft.allDay ? "结束（含当天）" : label)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(selected ? accent : .secondary)
                    HStack(spacing: 7) {
                        Text(day)
                        Text("周\(weekday)").foregroundStyle(.secondary)
                    }
                    .font(.system(size: session.draft.allDay ? 17 : 15, weight: .semibold))
                    .lineLimit(1).minimumScaleFactor(0.78)
                }
                .frame(maxWidth: .infinity, minHeight: 78, alignment: .leading)
                .padding(.leading, 14)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(selected ? .isSelected : [])
            .help(readOnly ? "查看\(label)日期" : "在左侧月历中选择\(label)日期")
            if !session.draft.allDay {
                if readOnly {
                    Text(value, style: .time).font(.system(size: 20, weight: .medium)).monospacedDigit()
                        .padding(.trailing, 14).fixedSize()
                } else {
                    EventTimeField(label: label + "时间", calendar: session.calendar, date: endpoint(end)) {
                        showTime(end: end)
                    }
                    .fixedSize()
                    .padding(.horizontal, 8).frame(minHeight: 42)
                    .background {
                        RoundedRectangle(cornerRadius: 9)
                            .fill(Color(nsColor: .controlBackgroundColor).opacity(0.85))
                            .onTapGesture { showTime(end: end) }
                    }
                    .overlay {
                        RoundedRectangle(cornerRadius: 9)
                            .strokeBorder(selected && choosingTime ? accent : .clear)
                            .allowsHitTesting(false)
                    }
                    .help("点击选择时、分，也可直接输入时间")
                    .padding(.trailing, 14)
                }
            }
        }
        .background(selected ? accent.opacity(0.08) : .primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 12))
        .overlay {
            RoundedRectangle(cornerRadius: 12).strokeBorder(selected ? accent.opacity(0.6) : .clear)
                .allowsHitTesting(false)
        }
    }

    @ViewBuilder private var status: some View {
        if openFailed {
            Label("无法打开系统日历，请稍后重试。", systemImage: "exclamationmark.triangle")
        } else if let message = session.failure {
            Label(message, systemImage: "exclamationmark.triangle")
        } else if let restriction = session.detail?.restriction {
            Label(restriction + "，请在系统日历中查看", systemImage: "lock").foregroundStyle(.secondary)
        } else if !session.draft.title.isEmpty && session.draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            Label("请填写日程标题", systemImage: "exclamationmark.triangle").foregroundStyle(.red)
        } else if let duration = session.draft.durationLabel(in: session.calendar) {
            Label(duration, systemImage: "clock").foregroundStyle(.secondary)
        } else {
            Label(session.draft.allDay ? "结束日期应与开始日期相同或更晚" : "结束时间需晚于开始时间",
                  systemImage: "exclamationmark.triangle").foregroundStyle(.red)
        }
    }

    private func submit(_ action: () -> Void) {
        // 在提交锁定表单之前结束原生时间输入，避免 SwiftUI 刷新中再切换第一响应者。
        if let window = NSApp.windows.first(where: { $0.firstResponder is EventTimeField.Clock }) {
            guard window.makeFirstResponder(nil) else { return }
        }
        action()
    }

    private var actions: some View {
        HStack(spacing: 10) {
            if readOnly || session.failure != nil {
                Button("打开系统日历") {
                    openFailed = !NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Calendar.app"))
                }
            } else if session.reference != nil && session.detail != nil {
                Button("删除…", systemImage: "trash", role: .destructive) { confirmingDelete = true }
                    .buttonStyle(.borderless).foregroundStyle(.red)
                    .confirmationDialog("从系统日历中删除这条日程？", isPresented: $confirmingDelete, titleVisibility: .visible) {
                        Button("删除日程", role: .destructive) { submit(session.confirmDeletion) }
                    }
            }
            Spacer()
            Button {
                if session.changed { confirmingDiscard = true } else { session.close() }
            } label: {
                Text(readOnly ? "关闭" : "取消")
                    .frame(width: 68, height: 32)
                    .background(.primary.opacity(0.07), in: Capsule())
            }
            .buttonStyle(.plain)
            .confirmationDialog("放弃未保存的更改？", isPresented: $confirmingDiscard, titleVisibility: .visible) {
                Button("放弃更改", role: .destructive) { session.close() }
            }
            if !readOnly && session.detail != nil {
                Button { submit(session.save) } label: {
                    Text("保存").fontWeight(.semibold)
                        .frame(width: 76, height: 32)
                        .foregroundStyle(session.canSave ? (scheme == .dark ? Color.black : .white) : Color.primary)
                        .background(session.canSave ? accent : Color.primary.opacity(0.12), in: Capsule())
                }
                .buttonStyle(.plain).keyboardShortcut(.defaultAction)
                .disabled(!session.canSave)
            }
        }
        .controlSize(.large)
    }
}

private struct EventMonth: View {
    let calendar: Calendar
    let options: CalendarModule.Options
    let today: Date
    let first: Date
    let last: Date
    let selected: Date
    let accent: Color
    @Binding var browsing: Date?
    let select: (Date) -> Void
    @State private var hovered: Date?
    @Environment(\.colorScheme) private var scheme

    private var month: Date { browsing ?? selected }

    var body: some View {
        let days = calendar.monthGrid(for: month, mondayFirst: options.mondayFirst)
        VStack(spacing: 4) {
            HStack(spacing: 2) {
                Text(verbatim: "\(calendar.component(.year, from: month)) 年 \(calendar.component(.month, from: month)) 月")
                    .font(.system(size: 16, weight: .semibold)).accessibilityAddTraits(.isHeader)
                Spacer()
                arrow(-1)
                Button("今天") { select(today) }
                    .buttonStyle(.plain).foregroundStyle(accent).fontWeight(.medium)
                    .help("选择今天")
                arrow(1)
            }
            .padding(.leading, 8)
            .padding(.bottom, 4)
            HStack(spacing: 0) {
                ForEach(options.weekdays, id: \.self) { name in
                    Text(name).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 20)
                }
            }
            .accessibilityHidden(true)
            ForEach(0..<6, id: \.self) { row in
                HStack(spacing: 0) {
                    ForEach(days.dropFirst(row * 7).prefix(7), id: \.self) { day in
                        cell(day)
                    }
                }
            }
        }
    }

    private func arrow(_ offset: Int) -> some View {
        Button {
            browsing = calendar.date(byAdding: .month, value: offset, to: month)
        } label: {
            Image(systemName: offset < 0 ? "chevron.left" : "chevron.right")
                .font(.system(size: 12, weight: .semibold))
                .frame(width: 28, height: 26).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(offset < 0 ? "上个月" : "下个月")
    }

    // 限制编辑时仍要能读清日期。
    private struct DayPressStyle: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View {
            configuration.label.opacity(configuration.isPressed ? 0.6 : 1)
        }
    }

    private func cell(_ day: Date) -> some View {
        let current = calendar.isDate(day, inSameDayAs: selected)
        let isToday = calendar.isDate(day, inSameDayAs: today)
        let inMonth = calendar.isDate(day, equalTo: month, toGranularity: .month)
        let inRange = first < last && day >= first && day <= last
        let ink: Color = current ? (scheme == .dark ? .black : .white) :
            isToday || inRange ? accent : inMonth ? .primary : .secondary.opacity(0.55)
        return Button { select(day) } label: {
            Text(String(calendar.component(.day, from: day)))
                .font(.system(size: 14, weight: current || isToday ? .bold : .medium, design: .rounded))
                .foregroundStyle(ink)
                .frame(width: 28, height: 28)
                .background(current ? accent : accent.opacity(hovered == day ? 0.20 : 0), in: Circle())
                .overlay(Circle().strokeBorder(isToday && !current ? accent : .clear))
                .frame(maxWidth: .infinity)
                .background {
                    if inRange {
                        accent.opacity(0.12)
                            .clipShape(UnevenRoundedRectangle(topLeadingRadius: day == first ? 14 : 0,
                                                            bottomLeadingRadius: day == first ? 14 : 0,
                                                            bottomTrailingRadius: day == last ? 14 : 0,
                                                            topTrailingRadius: day == last ? 14 : 0))
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(DayPressStyle())
        .onHover { inside in
            if inside { hovered = day }
            else if hovered == day { hovered = nil }
        }
        .accessibilityLabel(Text(day, format: .dateTime.year().month().day().weekday()))
        .accessibilityAddTraits(current ? .isSelected : [])
    }
}

/// 保留 macOS 的分段输入、键盘步进和 12/24 小时偏好，字号与日期并排阅读。
private struct EventTimeField: NSViewRepresentable {
    let label: String
    let calendar: Calendar
    @Binding var date: Date
    let focus: () -> Void
    @Environment(\.isEnabled) var isEnabled

    final class Clock: NSDatePicker {
        var onChange: ((Date) -> Void)?
        var focus: (() -> Void)?

        override func mouseDown(with event: NSEvent) {
            if window?.firstResponder === self { focus?() }
            super.mouseDown(with: event)
        }

        override func becomeFirstResponder() -> Bool {
            guard super.becomeFirstResponder() else { return false }
            focus?()
            return true
        }

        @objc func commit() { onChange?(dateValue) }
    }

    func makeNSView(context: Context) -> Clock {
        let view = Clock()
        view.datePickerStyle = .textField
        view.datePickerElements = .hourMinute
        view.calendar = calendar
        view.timeZone = calendar.timeZone
        view.font = .monospacedDigitSystemFont(ofSize: 20, weight: .medium)
        view.isBezeled = false
        view.isBordered = false
        view.drawsBackground = false
        view.target = view
        view.action = #selector(Clock.commit)
        view.isContinuous = true
        view.setAccessibilityLabel(label)
        return view
    }

    func updateNSView(_ view: Clock, context: Context) {
        view.isEnabled = isEnabled
        if view.dateValue != date { view.dateValue = date }
        view.focus = focus
        view.onChange = { newTime in
            guard newTime != date else { return }
            focus()
            date = newTime
        }
    }
}

/// 与月历占用同一块区域。鼠标按五分钟选，原生时间框仍能逐分钟编辑。
private struct ClockChoices: View {
    let calendar: Calendar
    let end: Bool
    let accent: Color
    @Binding var date: Date
    let done: () -> Void
    @State private var hovered: Int?
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(spacing: 8) {
            HStack {
                Text(end ? "结束时间" : "开始时间").font(.system(size: 16, weight: .semibold))
                Spacer()
                Button(action: done) {
                    Label("返回月历", systemImage: "calendar")
                }
                .buttonStyle(.plain).foregroundStyle(accent)
            }
            .frame(height: 26).padding(.horizontal, 6)
            choices(hours: true)
            choices(hours: false)
        }
    }

    private func choices(hours: Bool) -> some View {
        let hour = calendar.component(.hour, from: date)
        let minute = calendar.component(.minute, from: date)
        return VStack(alignment: .leading, spacing: 3) {
            Text(hours ? "小时" : "分钟").font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary).padding(.leading, 6)
            ForEach(0..<(hours ? 4 : 2), id: \.self) { row in
                HStack(spacing: 3) {
                    ForEach(0..<6, id: \.self) { column in
                        let number = (row * 6 + column) * (hours ? 1 : 5)
                        let key = hours ? number : number + 24
                        let current = number == (hours ? hour : minute)
                        let next = current ? date : calendar.date(bySettingHour: hours ? number : hour,
                            minute: hours ? minute : number, second: 0, of: date, matchingPolicy: .strict)
                        Button {
                            guard let next, calendar.isDate(next, inSameDayAs: date) else { return }
                            date = next
                            if !hours { done() }
                        } label: {
                            Text(String(format: "%02d", number))
                                .font(.system(size: 14, weight: .medium, design: .rounded))
                                .foregroundStyle(current ? (scheme == .dark ? Color.black : .white) : .primary)
                                .frame(maxWidth: .infinity, minHeight: 25)
                                .background(current ? accent : accent.opacity(hovered == key ? 0.16 : 0),
                                            in: RoundedRectangle(cornerRadius: 8))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .onHover { inside in
                            if inside { hovered = key }
                            else if hovered == key { hovered = nil }
                        }
                        .disabled(next.map { !calendar.isDate($0, inSameDayAs: date) } ?? true)
                        .accessibilityLabel("\(number)" + (hours ? " 时" : " 分"))
                        .accessibilityAddTraits(current ? .isSelected : [])
                    }
                }
            }
        }
    }
}
