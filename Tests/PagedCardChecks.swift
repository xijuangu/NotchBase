import SwiftUI
import NotchBaseSDK

/// 以面板真实内容宽度离屏排版，覆盖满组、末组和单组。只用合成数据。
@MainActor
enum PagedCardChecks {
    private struct Events: CalendarManaging {
        let count: Int
        var countsByDay: [Date: Int] = [:]
        var access: CalendarAccess { .full }
        func requestAccess() async -> Bool { fatalError("不应申请日历权限") }
        func detail(for reference: CalendarReference?, initial: CalendarDraft) async throws -> CalendarDetail {
            CalendarDetail(calendarID: "local", name: "演示日历", draft: initial, restriction: nil)
        }
        func apply(_ draft: CalendarDraft?, replacing reference: CalendarReference?, in calendarID: String) async throws {
            fatalError("排版检查不应写入日历")
        }
        func events(in month: DateInterval, includingTitles: Bool) async -> [CalendarEntry] {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = .gmt
            precondition(calendar.dateInterval(of: .month, for: month.start) == month)
            var result: [CalendarEntry] = []
            var day = month.start
            while day < month.end {
                let end = calendar.date(byAdding: .day, value: 1, to: day)!
                for i in 0..<(countsByDay[day] ?? count) {
                    result.append(CalendarEntry(start: day.addingTimeInterval(Double(i)), end: end,
                        allDay: false, title: i == 0 ? "短" : String(repeating: "长标题", count: 30)))
                }
                day = end
            }
            return result
        }
    }

    private static func height(_ module: any NotchModule) -> CGFloat {
        let view = module.makeExpandedView().frame(width: 354).environmentObject(PanelSession())
        return NSHostingView(rootView: view).fittingSize.height
    }

    static func run() async {
        func controlsWidth(_ page: Int) -> CGFloat {
            let controls = CardPageControls(subject: "入口", page: page, count: 10, turn: { _ in })
            return NSHostingView(rootView: controls).fittingSize.width
        }
        precondition(controlsWidth(8) == controlsWidth(9), "第 9、10 组的翻页按钮应保持对齐")
        let suite = "dev.notchbase.paged-card-checks." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
        let names = ["README.md", "docs", "Tests", String(repeating: "中🛠️", count: 12), "NOTICE"]
        var single: [CGFloat] = []
        for count in [1, 4, 5] {
            let shelves = URL.temporaryDirectory.appending(path: suite, directoryHint: .isDirectory)
            defer { try? FileManager.default.removeItem(at: shelves) }
            let urls = names.prefix(count).map { root.appendingPathComponent($0, isDirectory: false) }
            let entries = urls.map { QuickAccessModule.Entry(id: UUID(), url: $0) }
            defaults.set(try! JSONEncoder().encode(entries), forKey: "modules.data.quick-access.entries")
            let quick = QuickAccessModule(defaults: defaults)
            let files = FileShelfModule(defaults: defaults, snapshot: ShelfSnapshot("files", directory: shelves))
            let text = TextShelfModule(defaults: defaults, snapshot: ShelfSnapshot("text", directory: shelves)) {
                _ in fatalError("不应写入剪贴板")
            }
            let calendar = CalendarModule(defaults: defaults, now: { Date(timeIntervalSince1970: 1_750_000_000) },
                                          timeZone: { TimeZone(secondsFromGMT: 0)! },
                                          makeSource: { Events(count: count) })
            let modules: [any NotchModule] = [quick, files, text, calendar]
            modules.forEach { $0.activationDidChange(isActive: true) }
            defer { modules.forEach { $0.activationDidChange(isActive: false) } }
            precondition(files.receiveFiles(urls))
            for item in entries { precondition(text.receiveText(item.name)) }
            calendar.panelVisibilityDidChange(isVisible: true)
            calendar.connectEvents()
            await calendar.query?.value
            precondition(calendar.entries.count == count && quick.entries.count == count)
            let first = modules.map { height($0) }
            if count == 1 { single = first; continue }
            precondition(zip(first, single).allSatisfy { $0 > $1 && $1 > 0 }, "单组应按实际条目收紧")
            quick.movePage(forward: false)
            text.movePage(forward: false)
            files.movePage(forward: false)
            for _ in 1..<calendar.pageCount { calendar.movePage(forward: true) }
            precondition(quick.visible.count == count - 3 && text.visibleEntries.count == count - 3)
            precondition(files.visibleFiles.count == count - 3 && calendar.page == calendar.pageCount - 1)
            for (module, full) in zip(modules, first) {
                let last = height(module)
                precondition(last == full, "\(module.title)翻到末组高度变化 \(full) → \(last)")
            }
        }
        let sample = (1...11).map {
            QuickAccessModule.Entry(id: UUID(), url: root.appendingPathComponent("演示入口-\($0)", isDirectory: true))
        }
        defaults.set(try! JSONEncoder().encode(sample), forKey: "modules.data.quick-access.entries")
        let variable = QuickAccessModule(defaults: defaults)
        var preceding: CGFloat = 0
        for rows in [1, 2, 4, 6, 10] {
            variable.options.pageSize = rows
            let full = height(variable)
            precondition(full > preceding && variable.visible.count == rows)
            variable.movePage(forward: false)
            precondition(height(variable) == full, "修改每页数量后，末页按钮不能跳动")
            variable.movePage(forward: true)
            preceding = full
        }
        print("卡片分页检查通过 · 单组自然高度、入口每页 1–10 项、多组页脚位置稳定")
        await checkCalendarDayHeights(defaults: defaults)
        await checkCalendarEditor(defaults: defaults)
    }

    private static func checkCalendarDayHeights(defaults: UserDefaults) async {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let first = calendar.date(from: DateComponents(year: 2027, month: 1, day: 1))!
        let second = calendar.date(byAdding: .day, value: 1, to: first)!
        // 2026 年 12 月和 2027 年 1 月均为五周，比较整张卡片时能单独观察日程区高度。
        let previousMonth = calendar.date(byAdding: .month, value: -1, to: first)!
        var heights: [Int: CGFloat] = [:]
        for (a, b) in [(0, 1), (2, 5), (2, 0), (2, 1)] {
            let source = Events(count: a, countsByDay: [second: b, previousMonth: b])
            let model = CalendarModule(defaults: defaults, now: { first }, timeZone: { .gmt }, makeSource: { source })
            model.activationDidChange(isActive: true)
            defer { model.activationDidChange(isActive: false) }
            model.panelVisibilityDidChange(isVisible: true)
            model.connectEvents()
            await model.query?.value
            precondition(model.entries.count == a)
            let initial = height(model)
            heights[a < 2 ? 1 : 2] = initial
            for day in [second, first, second, first] {
                model.select(day)
                let count = day == first ? a : b
                precondition(model.query == nil && model.entries.count == count, "同月切日应同步命中缓存")
                precondition(height(model) == heights[count < 2 ? 1 : 2], "零条与一条等高，两条与多条等高")
            }
            model.select(previousMonth)
            precondition(model.query != nil && model.entries.isEmpty && height(model) == initial,
                         "跨月未命中时只保留日程区高度")
            await model.query?.value
            precondition(model.entries.count == b)
            model.panelVisibilityDidChange(isVisible: false)
            precondition(model.query == nil && model.entries.isEmpty)
            model.panelVisibilityDidChange(isVisible: true)
            precondition(model.query == nil && model.entries.count == b && height(model) == heights[b < 2 ? 1 : 2],
                         "重新显示时应同步恢复当前月日程和高度")
        }
        precondition(heights[2]! > heights[1]!)
        print("日历切日通过 · 2027-01-01 与 01-02 同月命中、跨月等待等高、隐藏清空与缓存恢复")
    }

    private static func checkCalendarEditor(defaults: UserDefaults) async {
        let registry = ModuleRegistry(defaults: defaults)
        let model = CalendarModule(defaults: defaults, timeZone: { .gmt }, makeSource: { Events(count: 0) })
        precondition(registry.register(model))
        registry.setEnabled(true, for: model)
        let editor = ModuleEditor()
        let runtime = ModuleRuntime(registry: registry, editor: editor) { _, _, _ in true }
        runtime.connect()
        model.connectEvents()
        precondition(runtime.perform(.init(moduleID: model.id, actionID: "new")))
        guard let window = NSApp.windows.first(where: { $0.isVisible && $0.delegate === editor }),
              let body = window.contentView, let session = model.editor else { fatalError("日历编辑窗口未打开") }
        window.alphaValue = 0
        let initial = body.bounds.size
        await session.task?.value
        try? await Task.sleep(for: .milliseconds(250))
        precondition(session.detail?.calendarID == "local" && body.bounds.size == initial)
        precondition(window.contentMinSize.width >= 620 && window.contentMinSize.height >= 430)
        window.setContentSize(window.contentMinSize)
        body.layoutSubtreeIfNeeded()
        func timeFields(_ view: NSView) -> [NSDatePicker] {
            if let picker = view as? NSDatePicker { return [picker] }
            return view.subviews.flatMap { timeFields($0) }
        }
        let fields = timeFields(body).sorted { $0.dateValue < $1.dateValue }
        let original = session.draft
        precondition(fields.count == 2 && fields[0].dateValue == original.start && fields[1].dateValue == original.end)
        for field in fields {
            precondition(field.isEnabled && body.bounds.contains(field.convert(field.bounds, to: body)))
        }
        fields[0].dateValue = original.start.addingTimeInterval(3600)
        precondition(fields[0].sendAction(fields[0].action, to: fields[0].target))
        precondition(session.draft.end == original.end.addingTimeInterval(3600))
        fields[1].dateValue = session.draft.end.addingTimeInterval(900)
        precondition(fields[1].sendAction(fields[1].action, to: fields[1].target))
        precondition(session.draft.end.timeIntervalSince(session.draft.start) == 2700)
        session.draft = original
        session.setAllDay(true)
        try? await Task.sleep(for: .milliseconds(160))
        precondition(timeFields(body).isEmpty && body.bounds.size == window.contentMinSize)
        session.setAllDay(false)
        try? await Task.sleep(for: .milliseconds(160))
        precondition(session.draft == original && timeFields(body).count == 2 && !session.changed)
        // 即使 AppKit 暂时保留了旧窗口和内容视图，关闭后也不能占用编辑器。
        window.performClose(nil)
        try? await Task.sleep(for: .milliseconds(250))
        precondition(!window.isVisible && model.editor == nil)
        withExtendedLifetime(body) {}
        registry.shutdown()
        print("日历编辑窗口通过 · 加载和全天切换尺寸稳定、最小窗口、原生时间输入、关闭释放")
    }
}
