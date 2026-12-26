import AppKit
import SwiftUI
#if canImport(NotchBaseSDK)
import NotchBaseSDK
#endif

/// 只从合成模块和隔离偏好打开测试进程自己的面板。屏幕图像只来自本窗口的内容视图。
@MainActor
enum NoticePanelChecks {
    private final class Card: CompactNoticeProviding {
        let id: String
        let title: String
        let icon = "hammer"
        private(set) var visible = false
        private(set) var visibilityChanges = 0
        weak var host: (any ModuleHost)?
        init(_ id: String, _ title: String) { self.id = id; self.title = title }
        func connect(to host: any ModuleHost) { self.host = host }
        func panelVisibilityDidChange(isVisible: Bool) {
            visible = isVisible
            visibilityChanges += 1
        }
        func makeCompactLeadingView() -> AnyView? { id == "links" ? AnyView(Circle().fill(.red)) : nil }
        func makeCompactTrailingView() -> AnyView? { id == "build" ? AnyView(Circle().fill(.green)) : nil }
        func makeExpandedView() -> AnyView {
            if id == "history" {
                return AnyView(VStack(alignment: .leading) {
                    ForEach(1...35, id: \.self) { index in
                        Text("传输记录 · 第 \(index) 项").frame(height: 24)
                    }
                })
            }
            return AnyView(Text(id == "build" ? "构建成功" : "项目资料 · 设计资源 · 需求文档")
                .frame(maxWidth: .infinity, minHeight: 66, alignment: .leading))
        }
        func post(_ text: String) -> (any CompactNoticeTicket)? {
            (host as? any CompactNoticeHost)?.post(.init(right: .init(text: text)))
        }
    }

    private final class Clock { var now: TimeInterval = 0 }
    private final class Pointer { var point: NSPoint = .zero }

    private final class TimerClock: FocusTimerClock {
        var now: Duration = .zero
        private var deadline: Duration?
        private var pending: (@MainActor () -> Void)?
        func schedule(at instant: Duration, _ action: @escaping @MainActor () -> Void) {
            deadline = instant
            pending = action
        }
        func cancel() { pending = nil; deadline = nil }
        func advance(by seconds: Int) {
            now += .seconds(seconds)
            guard let deadline, deadline <= now else { return }
            let event = pending
            cancel()
            event?()
        }
    }

    static func run() async {
        guard let screen = NSScreen.screens.first else { fatalError("请在图形会话中运行") }
        let suite = "dev.notchbase.notice-checks." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        settings.hoverMode = .off
        let registry = ModuleRegistry(defaults: defaults)
        let layout = PageLayout(defaults: defaults)
        let entry = Card("links", "常用入口"), build = Card("build", "构建状态")
        registry.register(entry)
        registry.register(build)
        layout.setPageCount(3)
        layout.setPageIndex(1, forModuleID: build.id)
        let clock = Clock()
        let queue = NoticeQueue(now: { clock.now })
        let point = NSPoint(x: screen.frame.minX + 10, y: screen.frame.midY)
        let pointer = Pointer()
        pointer.point = point
        let controller = NotchCoordinator(settings: settings, registry: registry, pageLayout: layout,
                                          noticeQueue: queue, pointerLocation: { pointer.point })
        let runtime = ModuleRuntime(registry: registry, editor: ModuleEditor(), notices: queue,
                                    allowsNotices: { settings.compactNotices && settings.allowsNotices(from: $0) }) {
            _, _, _ in fatalError("提醒不应请求临时展开")
        }
        controller.start(monitorPointer: false)
        runtime.connect()
        defer { controller.stop(); registry.shutdown(); withExtendedLifetime(runtime) {} }
        func settle(_ expected: PanelMode) async {
            for _ in 0..<80 where controller.mode != expected { try? await Task.sleep(for: .milliseconds(50)) }
            try? await Task.sleep(for: .milliseconds(120))
            for _ in 0..<40 where expected != .hidden && queue.current != nil && !queue.isPaused && queue.remaining == nil {
                try? await Task.sleep(for: .milliseconds(30))
            }
            guard controller.mode == expected else {
                print("提醒应显示为 \(expected)，当前为 \(controller.mode)")
                exit(1)
            }
        }
        let key = NSApp.keyWindow
        func snapshot(_ name: String) -> CGSize {
            guard let window = NSApp.windows.first(where: { $0.isVisible && $0.level == IslandWindowLevel.panel }),
                  let host = window.contentView,
                  let shape = window.screen?.screenGeometry.panelRect(fitting: host.fittingSize) else {
                fatalError("缺少通知窗口")
            }
            let rect = host.convert(window.convertFromScreen(shape), from: nil).intersection(host.bounds)
            let bitmap = host.bitmapImageRepForCachingDisplay(in: rect)!
            host.cacheDisplay(in: rect, to: bitmap)
            if CommandLine.arguments.contains("--notices") {
                let dir = URL(filePath: FileManager.default.currentDirectoryPath).appending(path: "build/checks/mac-notices")
                try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                try! bitmap.representation(using: .png, properties: [:])!.write(to: dir.appending(path: name + ".png"))
            }
            if name == "progress" {
                let symbol = (0..<bitmap.pixelsWide / 2).contains { x in
                    (0..<bitmap.pixelsHigh).contains { y in
                        guard let c = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { return false }
                        return c.alphaComponent > 0.5 && c.greenComponent - c.redComponent > 0.3
                    }
                }
                guard symbol else { print("下载图标应与左侧文字一起可见"); exit(1) }
            }
            return shape.size
        }
        let notice = build.post("构建完成")!
        await settle(.compact)
        let compact = snapshot("compact")
        precondition(NSApp.keyWindow === key && !settings.alwaysShowCompact && queue.remaining == 6)
        layout.setPageIndex(2, forModuleID: build.id)
        guard let window = NSApp.windows.first(where: { $0.isVisible && $0.level == IslandWindowLevel.panel }),
              let geometry = window.screen?.screenGeometry,
              let rect = geometry.panelRect(fitting: window.contentView!.fittingSize) else { fatalError("缺少通知窗口") }
        if let notch = geometry.notchRect {
            guard compact.height > notch.height + 25, compact.width >= notch.width else {
                print("结果应在刘海下方显示，实际宽度 \(compact.width)，刘海宽度 \(notch.width)")
                exit(1)
            }
        }
        let location = NSPoint(x: rect.midX, y: rect.midY)
        pointer.point = location
        controller.handlePointerMove(location)
        let click = NSEvent.mouseEvent(with: .leftMouseDown, location: window.convertPoint(fromScreen: location),
                                      modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                                      context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
        controller.handleLocalClick(click)
        await settle(.expanded)
        precondition(!notice.cancel() && queue.current == nil)
        precondition(controller.session.revealRequest?.moduleID == build.id && layout.currentPage == 2,
                     "应定位构建状态，当前第 \(layout.currentPage + 1) 页，定位 \(controller.session.revealRequest?.moduleID ?? "无")")
        controller.hide()
        pointer.point = point
        await settle(.hidden)
        controller.showPinned()
        await settle(.expanded)
        let missed = build.post("构建完成 · 12 秒")!
        await settle(.expanded)
        clock.now += 10
        queue.tick()
        controller.toggleRecentNotices()
        await settle(.expanded)
        try? await Task.sleep(for: .milliseconds(240))
        precondition(controller.session.showsRecent && queue.unreadCount == 1 && layout.currentPage == 0)
        _ = snapshot("recent")
        controller.openRecentNotice(missed.id)
        await settle(.expanded)
        precondition(!controller.session.showsRecent && queue.unreadCount == 0 && layout.currentPage == 2)
        precondition(controller.session.isPinned && controller.session.revealRequest?.moduleID == build.id)
        layout.setCurrentPage(0)
        await settle(.expanded)
        try? await Task.sleep(for: .milliseconds(240))
        let original = snapshot("before")
        precondition(layout.currentPage == 0 && controller.session.isPinned)
        // 与正式模块一致，在独立编辑窗口里输入。测试窗口不激活应用、不向系统发送按键。
        let editor = NSPanel(contentRect: .init(x: 0, y: 0, width: 280, height: 80),
                             styleMask: [.titled], backing: .buffered, defer: false)
        let input = NSTextView(frame: editor.contentView!.bounds)
        input.isAutomaticTextCompletionEnabled = false
        input.isContinuousSpellCheckingEnabled = false
        editor.contentView = input
        editor.alphaValue = 0
        editor.orderBack(nil)
        precondition(editor.makeFirstResponder(input))
        input.insertText("编写计划", replacementRange: NSRange(location: 0, length: 0))
        let selection = NSRange(location: 2, length: 2)
        input.setSelectedRange(selection)
        func editing() -> Bool {
            editor.firstResponder === input && input.selectedRange() == selection && input.string == "编写计划"
        }
        precondition(editing())
        let alert = build.post("构建完成")!
        await settle(.expanded)
        try? await Task.sleep(for: .milliseconds(240))
        let during = snapshot("during")
        precondition(original.height + 36 <= during.height && original.width == during.width && queue.remaining == 6 && editing())
        precondition(entry.visible && !build.visible, "横幅应保留当前页模块的可见状态")
        precondition(layout.currentPage == 0 && controller.session.isPinned && NSApp.keyWindow === key)
        clock.now += 6
        queue.tick()
        await settle(.expanded)
        try? await Task.sleep(for: .milliseconds(240))
        precondition(snapshot("after") == original && !alert.cancel() && queue.current == nil && editing())
        editor.orderOut(nil)
        editor.contentView = nil
        editor.close()
        precondition(layout.currentPage == 0 && controller.session.isPinned && NSApp.keyWindow === key)
        let first = build.post("构建完成")!
        let follow = entry.post("资料已整理")!
        await settle(.expanded)
        layout.setPageIndex(1, forModuleID: build.id)
        controller.openNotice(first.id)
        await settle(.expanded)
        precondition(controller.session.isPinned && layout.currentPage == 1 && queue.current?.id == follow.id)
        controller.openNotice(first.id)
        precondition(queue.current?.id == follow.id)
        controller.hide()
        clock.now += 5
        guard queue.elapsed == 0 else {
            print("窗口正在切换时，下一条应等到可读才计时")
            exit(1)
        }
        await settle(.compact)
        precondition(queue.remaining == 6 && queue.current?.id == follow.id)
        clock.now += 1
        let menu = NSMenu()
        NotificationCenter.default.post(name: NSMenu.didBeginTrackingNotification, object: menu)
        controller.handlePointerMove(point, dragging: true)
        clock.now += 10
        NotificationCenter.default.post(name: NSMenu.didEndTrackingNotification, object: menu)
        guard queue.isPaused && queue.elapsed == 1 else {
            print("拖动和菜单重叠时应暂停，当前可读时间 \(queue.elapsed)")
            exit(1)
        }
        controller.handlePointerMove(point)
        await settle(.compact)
        precondition(!queue.isPaused && queue.remaining == 5)
        clock.now += 5
        queue.tick()
        await settle(.hidden)

        // 隐藏中的专注计时与传输交错，到期保留卡片结果，原来的进度和完成分开播放。
        let timerClock = TimerClock()
        let timer = FocusTimerModule(defaults: defaults, clock: timerClock)
        registry.register(timer)
        layout.setPageIndex(2, forModuleID: timer.id)
        registry.setEnabled(true, for: timer)
        timer.start(.focus)
        let sender = build.host as! any CompactNoticeHost
        let progress = sender.post(.init(left: .init(icon: .download, text: "下载中"),
                                         right: .init(value: "68%", progress: 0.68)))!
        await settle(.compact)
        let initial = snapshot("progress")
        timerClock.advance(by: 25 * 60)
        precondition(timer.state == .finished && queue.current?.id == progress.id)
        clock.now += 1
        precondition(progress.update(side: .right, value: "100%", progress: 1))
        let result = build.post("下载完成")!
        await settle(.compact)
        precondition(snapshot("complete") == initial && queue.remaining == 2)
        clock.now += 2
        queue.tick()
        await settle(.compact)
        precondition(snapshot("timer").height >= initial.height + 16)
        precondition(queue.current?.source == timer.id && !progress.cancel())
        let status = StatusItemController(coordinator: controller, runtime: runtime, settings: settings, onOpenSettings: {})
        let menuIndex = status.menu.indexOfItem(withTitle: "查看通知 · 专注计时")
        guard menuIndex >= 0 else {
            print("菜单需提供当前提醒的键盘入口")
            exit(1)
        }
        status.menu.performActionForItem(at: menuIndex)
        await settle(.expanded)
        precondition(layout.currentPage == 2 && timer.state == .finished && queue.current?.id == result.id)
        controller.session.isPinned = true
        settings.setNotices(false, for: build.id)
        precondition(!result.cancel() && queue.current == nil && build.post("已静音") == nil)
        timer.start(.rest)
        settings.compactNotices = false
        timerClock.advance(by: 5 * 60)
        precondition(timer.state == .finished && queue.current == nil)
        settings.compactNotices = true
        precondition(build.post("仍然静音") == nil && queue.current == nil)

        // 常驻时修改左右选择，随后只撤回一个来源，另一来源按原顺序播完。
        settings.setNotices(true, for: build.id)
        settings.alwaysShowCompact = true
        controller.hide()
        await settle(.compact)
        precondition(build.visible && entry.visible)
        let a = build.post("构建完成")!
        let b = entry.post("资料已整理")!
        let c = build.post("构建完成")!
        let d = entry.post("文档已更新")!
        await settle(.compact)
        precondition(!build.visible && !entry.visible, "通知占用常驻区时，两个指示都应停止刷新")
        let changes = build.visibilityChanges + entry.visibilityChanges
        for percent in 0...100 { precondition(a.update(side: .right, progress: Double(percent) / 100)) }
        await settle(.compact)
        precondition(build.visibilityChanges + entry.visibilityChanges == changes && queue.remaining == 6)
        settings.leading = build.id
        settings.trailing = entry.id
        settings.setNotices(false, for: build.id)
        await settle(.compact)
        precondition(!a.cancel() && !c.cancel() && queue.current?.id == b.id)
        precondition(!build.visible && !entry.visible, "换侧和静音时下一条继续占用常驻区")
        NotificationCenter.default.post(name: NSMenu.didBeginTrackingNotification, object: menu)
        await settle(.compact)
        precondition(build.visible && entry.visible && queue.isPaused)
        queue.setPaused(true, reason: "fullScreen")
        NotificationCenter.default.post(name: NSMenu.didEndTrackingNotification, object: menu)
        await settle(.compact)
        controller.openNotice(b.id)
        controller.toggle()
        await settle(.expanded)
        precondition(queue.current?.id == b.id && controller.session.revealRequest == nil,
                     "全屏暂停时普通展开不应消费未显示的提醒")
        controller.hide()
        await settle(.compact)
        precondition(build.visible && entry.visible)
        queue.setPaused(false, reason: "fullScreen")
        await settle(.compact)
        precondition(!build.visible && !entry.visible && queue.remaining == 6)
        clock.now += 6
        queue.tick()
        await settle(.compact)
        precondition(queue.current?.id == d.id && queue.remaining == 6)
        clock.now += 6
        queue.tick()
        await settle(.compact)
        precondition(queue.current == nil && build.visible && entry.visible)
        guard let bar = NSApp.windows.first(where: { $0.isVisible && $0.level == IslandWindowLevel.panel }),
              let shape = bar.screen?.screenGeometry.panelRect(fitting: bar.contentView!.fittingSize) else {
            fatalError("常驻区应恢复两项指示")
        }
        let left = NSPoint(x: shape.minX + 15, y: shape.midY)
        pointer.point = left
        controller.handlePointerMove(left)
        let press = NSEvent.mouseEvent(with: .leftMouseDown, location: bar.convertPoint(fromScreen: left),
                                       modifierFlags: [], timestamp: 0, windowNumber: bar.windowNumber,
                                       context: nil, eventNumber: 2, clickCount: 1, pressure: 1)!
        controller.handleLocalClick(press)
        await settle(.expanded)
        precondition(controller.session.revealRequest?.moduleID == build.id)
        controller.hide()
        pointer.point = point
        await settle(.compact)
        let last = entry.post("已保存")!
        await settle(.compact)
        settings.alwaysShowCompact = false
        await settle(.compact)
        precondition(queue.current?.id == last.id)
        clock.now += 6
        queue.tick()
        await settle(.hidden)
        precondition(!build.visible && !entry.visible)

        // 已展开、未固定的长页有自己的滚动位置，结果提醒保留已滚动的内容位置。
        registry.register(Card("history", "传输历史"))
        controller.expand()
        await settle(.expanded)
        func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
        guard let host = NSApp.windows.first(where: { $0.isVisible && $0.level == IslandWindowLevel.panel })?.contentView,
              let scroll = descendants(host).compactMap({ $0 as? NSScrollView }).first(where: {
                  ($0.documentView?.frame.height ?? 0) > $0.contentView.bounds.height + 120
              }) else { fatalError("测试页需要纵向滚动") }
        let clip = scroll.contentView
        clip.scroll(to: NSPoint(x: 0, y: 120))
        scroll.reflectScrolledClipView(clip)
        await settle(.expanded)
        let saved = clip.bounds
        precondition(saved.minY > 0 && !controller.session.isPinned)
        // NSClipView 在窗口高度动画中会按屏幕像素对齐，核对最上方的内容没有移动超过一像素。
        let pixel = 1 / screen.backingScaleFactor
        func retainedPosition() -> Bool {
            abs(clip.bounds.minY - saved.minY) <= pixel && clip.bounds.minX == saved.minX
        }
        let scrolled = snapshot("scrolled-before")
        let draft = entry.post("已保存")!
        await settle(.expanded)
        try? await Task.sleep(for: .milliseconds(240))
        let withMessage = snapshot("scrolled-during")
        precondition(scrolled.width == withMessage.width && withMessage.height <= scrolled.height + 2 && retainedPosition(),
                     "结果横条前后 \(scrolled) → \(withMessage)，视口 \(saved) → \(clip.bounds)，文档 \(scroll.documentVisibleRect)，翻转 \(clip.isFlipped)")
        clock.now += 6
        queue.tick()
        await settle(.expanded)
        try? await Task.sleep(for: .milliseconds(240))
        precondition(snapshot("scrolled-after") == scrolled && retainedPosition() && clip.bounds.size == saved.size && !draft.cancel(),
                     "收起横条前后的滚动位置 \(saved) → \(clip.bounds)")
        precondition(!controller.session.isPinned && layout.currentPage == 0 && NSApp.keyWindow === key)
        controller.hide()
        await settle(.hidden)
        // 高密度进度只刷新当前这一行，等待项无需窗口。每条用同一只可控时钟走完整段。
        settings.setNotices(true, for: build.id)
        let alternate = entry.host as! any CompactNoticeHost
        let batchCount = 250
        queue.setPaused(true, reason: "menu")
        let batch = (0..<batchCount).map { index in
            let source = index.isMultiple(of: 2) ? sender : alternate
            return source.post(.init(left: .init(icon: .download, text: "下载"),
                                     right: .init(value: "0%", progress: 0)))!
        }
        await settle(.hidden)
        precondition(Set(batch.map(\.id)).count == batchCount && queue.remaining == nil)
        queue.setPaused(false, reason: "menu")
        await settle(.compact)
        let burstWindow = NSApp.windows.first { $0.isVisible && $0.level == IslandWindowLevel.panel }!
        for step in 1...5_000 {
            precondition(batch[0].update(side: .right, progress: Double(step % 101) / 100))
        }
        for event in batch {
            for _ in 0..<400 {
                if queue.remaining != nil { break }
                try? await Task.sleep(for: .milliseconds(3))
            }
            precondition(burstWindow.isVisible && queue.current?.id == event.id && queue.remaining == 3)
            clock.now += 3
            queue.tick()
        }
        await settle(.hidden)
        precondition(!burstWindow.isVisible && queue.current == nil && batch.allSatisfy { !$0.cancel() })
        queue.clear()
        queue.setPaused(true, reason: "lock")
        queue.setPaused(true, reason: "screenSleep")
        timer.start(.rest)
        timerClock.advance(by: 5 * 60)
        let away = entry.post("资料已整理")!
        queue.setPaused(false, reason: "screenSleep")
        await settle(.hidden)
        precondition(queue.unreadCount == 2 && !controller.session.showsRecent)
        queue.setPaused(false, reason: "lock")
        await settle(.compact)
        let summary = queue.current!
        precondition(summary.isSummary && queue.remaining == 6 && queue.unreadCount == 2)
        _ = snapshot("returned")
        controller.openNotice(summary.id)
        await settle(.expanded)
        precondition(controller.session.showsRecent && queue.unreadCount == 2 && queue.current == nil)
        controller.openRecentNotice(away.id)
        await settle(.expanded)
        precondition(!controller.session.showsRecent && controller.session.revealRequest?.moduleID == entry.id)
        precondition(queue.unreadCount == 1 && queue.recent.count == 2)
        controller.hide()
        await settle(.hidden)
        print("PASS 紧凑通知 · \(batchCount) 条依次显示，5,000 次进度更新，使用同一窗口")
        await checkLastPage(module: entry)
        print("通知窗口检查通过 · 刘海下展、标题横条、选区和滚动、恢复紧凑区、返回摘要、未读、进度、计时、定位、静音与末段文字")
    }

    /// 时间表计算正确时，SwiftUI 仍可能跳过最后一次绘制。用笔画数明显不同的两段核对实际帧。
    private static func checkLastPage(module: Card) async {
        let queue = NoticeQueue()
        let display = NoticeDisplay(queue: queue)
        defer { display.stop() }
        let width = ceil(("田田田田" as NSString).size(withAttributes: [.font: NoticePresentation.font]).width)
        let size = CGSize(width: width, height: 21)
        _ = queue.post(.init(right: .init(text: "一一一一田田田田")), source: module.id)
        func present(ready: Bool) {
            display.update(module: module, title: false, compact: size, split: false, ready: ready, reduced: true)
        }
        present(ready: false)
        let row = display.visible!
        precondition(row.pageChanges.count == 1 && row.frame(at: 2).right?.text == "田田田田")
        let host = NSHostingView(rootView: CompactNoticeView(display: display, presentation: row)
            .frame(width: width, height: size.height).background(.black))
        let panel = NSPanel(contentRect: .init(x: 24, y: 100, width: width, height: size.height),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.contentView = host
        panel.level = .floating
        panel.alphaValue = 0.05
        panel.ignoresMouseEvents = true
        panel.orderFrontRegardless()
        defer { panel.orderOut(nil); panel.close() }
        func ink() -> Int {
            let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
            host.cacheDisplay(in: host.bounds, to: bitmap)
            var pixels = 0
            for y in 0..<bitmap.pixelsHigh {
                for x in 0..<bitmap.pixelsWide {
                    if (bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB)?.redComponent ?? 0) > 0.5 { pixels += 1 }
                }
            }
            return pixels
        }
        try? await Task.sleep(for: .milliseconds(120))
        let first = ink()
        present(ready: true)
        try? await Task.sleep(for: .milliseconds(2200))
        let last = ink()
        precondition(first > 0 && last > first * 2, "减弱动态效果应播到末段，首帧 \(first) 像素，末帧 \(last) 像素")
    }
}
