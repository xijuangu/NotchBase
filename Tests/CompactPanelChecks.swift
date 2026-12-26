import AppKit
import SwiftUI
#if canImport(NotchBaseSDK)
import NotchBaseSDK
#endif

/// 在每块真实屏幕上只操作测试进程自己的窗口。用色块确认定位后的卡片确实可见。
@MainActor
enum CompactPanelChecks {
    private final class Pointer { var point = NSPoint.zero }

    private final class Card: NotchModule {
        let id: String
        let title = "紧凑提示测试"
        let icon = "square"
        var visible = false

        init(_ id: String) { self.id = id }
        func makeExpandedView() -> AnyView {
            if id == "above" { return AnyView(Color.blue.frame(height: 44)) }
            if id == "spacer" { return AnyView(Color.gray.frame(height: 480)) }
            return AnyView(Color(red: 1, green: 0, blue: 1).frame(height: 44))
        }
        func makeCompactLeadingView() -> AnyView? { id == "a" ? AnyView(Circle().fill(.red)) : nil }
        func makeCompactTrailingView() -> AnyView? { id == "b" ? AnyView(Circle().fill(.green)) : nil }
        func panelVisibilityDidChange(isVisible: Bool) { visible = isVisible }
    }

    static func run() async {
        await widthChecks()
        for screen in NSScreen.screens {
            await exercise(screen)
        }
    }

    @MainActor
    private final class SizingCard: ModuleLayoutProviding {
        let id: String
        let title = "排版测试"
        let icon = "arrow.down.circle"
        let request: ModuleSize
        var allocation: ModuleAllocation?
        init(_ id: String, _ request: ModuleSize) { self.id = id; self.request = request }
        func makeExpandedView() -> AnyView { AnyView(Text("演示片段.mov").frame(height: 48)) }
        func idealSize(in space: ModuleSpace) -> ModuleSize { request }
        func layoutDidChange(_ allocation: ModuleAllocation) { self.allocation = allocation }
    }

    static func widthChecks() async {
        let suite = "dev.notchbase.width-checks." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        let registry = ModuleRegistry(defaults: defaults)
        let layout = PageLayout(defaults: defaults)
        let transfer = SizingCard("transfer", .init(width: 560, height: 128))
        let shortcut = SizingCard("shortcut", .init())
        let normal = SizingCard("ordinary", .init())
        for card in [transfer, shortcut, normal] { registry.register(card) }
        let top = Card("above"), bottom = Card("below")
        for card in [top, bottom] { registry.bundle(card.id, card.title) { card } }
        layout.setPageCount(3)
        layout.setPageIndex(1, forModuleID: normal.id)
        for card in [top, bottom] { layout.setPageIndex(2, forModuleID: card.id) }
        let controller = NotchCoordinator(settings: settings, registry: registry, pageLayout: layout)
        controller.start(monitorPointer: false)
        defer { controller.stop() }
        controller.showPinned()
        try? await Task.sleep(for: .milliseconds(620))
        guard let root = NSApp.windows.first(where: { $0.isVisible && $0.level == IslandWindowLevel.panel })?.contentView
        else { fatalError("缺少排版检查窗口") }
        func viewport(_ view: NSView) -> NSScrollView? {
            // 换页后，SwiftUI 可能暂时保留已经完全透明的视图。
            if view.isHidden || view.alphaValue == 0 { return nil }
            if let scroll = view as? NSScrollView { return scroll }
            for child in view.subviews {
                if let scroll = viewport(child) { return scroll }
            }
            return nil
        }
        guard let original = viewport(root) else { fatalError("可重排卡片应有稳定的滚动容器") }
        for (tier, width) in [(PanelWidth.standard, CGFloat(354)), (.medium, 480), (.wide, 560)] {
            settings.panelWidth = tier
            try? await Task.sleep(for: .milliseconds(380))
            precondition(transfer.allocation?.size == CGSize(width: width, height: 128) &&
                         shortcut.allocation?.size.width == width && normal.allocation == nil,
                         "当前页应分配 \(width)，实际为 \(String(describing: transfer.allocation))")
        }
        // 固定为长页，分别核对含常显滚动条的总空间和留给模块的净宽。
        controller.session.contentLimit = 210
        let gutter = NSScroller.preferredScrollerStyle == .legacy
            ? NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy) : 0
        let limits: [CGFloat] = gutter > 0 ? [420, 420 + gutter] : [420]
        for limit in limits {
            controller.session.cardWidthLimit = limit
            try? await Task.sleep(for: .milliseconds(380))
            let usable = limit - gutter
            precondition(viewport(root) === original, "重排或出现滚动条时需要保留原容器")
            precondition(transfer.allocation?.size == CGSize(width: usable, height: 128) &&
                         shortcut.allocation?.size.width == usable && normal.allocation == nil,
                         "总宽 \(limit)，滚动条 \(gutter)，应分配 \(usable)，实际为 \(String(describing: transfer.allocation))")
        }
        layout.setCurrentPage(1)
        try? await Task.sleep(for: .milliseconds(380))
        precondition(normal.allocation?.size.width == 354 && controller.session.isPinned)
        precondition(viewport(root) != nil, "外装短页保留编辑环境")
        layout.setCurrentPage(2)
        func verifyViewport(height: CGFloat, atBottom: Bool = false) async {
            controller.session.contentLimit = height
            let fits = height == 240
            let scrolls = !fits || NSScroller.preferredScrollerStyle == .legacy
            // 等换页和高度动画结束，再核对实际滚动位置和卡片收到的可见性。
            try? await Task.sleep(for: .milliseconds(320))
            var stable = 0
            for _ in 0..<35 {
                let scroll = viewport(root)
                let offset = scroll?.contentView.bounds.minY ?? 0
                let correct = (scroll != nil) == scrolls && controller.session.isPinned &&
                    (atBottom ? offset > 70 : offset <= 1) &&
                    top.visible == !atBottom && bottom.visible == (fits || atBottom)
                stable = correct ? stable + 1 : 0
                if stable == 3 { return }
                try? await Task.sleep(for: .milliseconds(40))
            }
            let scroll = viewport(root)
            print("视口 \(height)，目标底部 \(atBottom)，期望滚动容器 \(scrolls)，偏移 \(String(describing: scroll?.contentView.bounds.minY))，顶卡 \(top.visible)，底卡 \(bottom.visible)")
            exit(1)
        }
        await verifyViewport(height: 240)
        await verifyViewport(height: 100)
        controller.session.revealRequest = .init(moduleID: bottom.id)
        await verifyViewport(height: 100, atBottom: true)
        guard let scroll = viewport(root) else { fatalError("定位后缺少滚动容器") }
        scroll.contentView.scroll(to: .zero)
        scroll.reflectScrolledClipView(scroll.contentView)
        await verifyViewport(height: 100)
        await verifyViewport(height: 240)
        await verifyViewport(height: 100)
        controller.session.revealRequest = .init(moduleID: bottom.id)
        await verifyViewport(height: 100, atBottom: true)
        print("面板宽度检查通过 · 同页等宽、三档上限、屏幕收窄、固定状态、编辑容器、短页、滚动与重新定位")
    }

    private static func exercise(_ screen: NSScreen) async {
        let suite = "dev.notchbase.compact-checks." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        settings.display = .followPointer
        settings.hideDelay = 250
        settings.alwaysShowCompact = true
        let registry = ModuleRegistry(defaults: defaults)
        let layout = PageLayout(defaults: defaults)
        let a = Card("a"), above = Card("above"), spacer = Card("spacer"), b = Card("b")
        for module in [a, above, spacer, b] { registry.register(module) }
        layout.setPageCount(3)
        layout.rememberPage = true
        layout.setPageIndex(1, forModuleID: a.id)
        layout.setPageIndex(2, forModuleID: above.id)
        layout.setPageIndex(2, forModuleID: spacer.id)
        layout.setPageIndex(2, forModuleID: b.id)
        let g = screen.screenGeometry
        let pointer = Pointer()
        let outside = NSPoint(x: screen.frame.minX + 10, y: screen.frame.midY)
        pointer.point = outside
        let controller = NotchCoordinator(settings: settings, registry: registry, pageLayout: layout,
                                          pointerLocation: { pointer.point })
        controller.start(monitorPointer: false)
        defer { controller.stop() }
        func move(_ point: NSPoint) {
            pointer.point = point
            controller.handlePointerMove(point)
        }
        func settle(_ mode: PanelMode) async {
            for _ in 0..<60 {
                if controller.mode == mode { break }
                try? await Task.sleep(for: .milliseconds(50))
            }
            precondition(controller.mode == mode, "面板应为 \(mode)，当前为 \(controller.mode)")
            try? await Task.sleep(for: .milliseconds(100))
        }
        await settle(.compact)
        guard let window = NSApp.windows.first(where: { $0.isVisible && $0.level == IslandWindowLevel.panel }),
              window.screen == screen, let host = window.contentView else { fatalError("常驻提示显示器错误") }
        let x = screen.frame.midX
        let top = screen.frame.maxY - (g.hasNotch ? 0 : g.menubarHeight + 20)
        let dx = (g.notchRect?.width ?? 0) / 2 + 16
        func click(_ offset: CGFloat) {
            let p = NSPoint(x: x + offset, y: g.notchRect?.midY ?? (top - 18))
            move(p)
            precondition(!window.ignoresMouseEvents && controller.mode == .compact)
            let event = NSEvent.mouseEvent(with: .leftMouseDown, location: window.convertPoint(fromScreen: p),
                                          modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                                          context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
            controller.handleLocalClick(event)
        }
        func snapshot() -> NSBitmapImageRep {
            let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
            host.cacheDisplay(in: host.bounds, to: bitmap)
            return bitmap
        }
        func black(_ bitmap: NSBitmapImageRep, belowTop: CGFloat) {
            let y = Int((screen.frame.maxY - top + belowTop) * window.backingScaleFactor)
            let pixel = bitmap.colorAt(x: bitmap.pixelsWide / 2 - 8, y: y)!.usingColorSpace(.sRGB)!
            precondition(pixel.alphaComponent > 0.97 && max(pixel.redComponent, pixel.greenComponent, pixel.blueComponent) < 0.04,
                         "面板应为不透明黑色，实际为 \(pixel)")
        }

        precondition(a.visible && b.visible && !spacer.visible && window.ignoresMouseEvents)
        black(snapshot(), belowTop: 6)
        click(dx)
        await settle(.expanded)
        precondition(layout.currentPage == 2 && !controller.session.staysOpen && !a.visible && b.visible)
        let bitmap = snapshot()
        black(bitmap, belowTop: (g.notchRect?.height ?? 0) + 8)
        // 不同显示器下同一个洋红色的 sRGB 分量有差异。检查可见高度和通道差值。
        let visibleRows = (0..<bitmap.pixelsHigh).filter { y in
            guard let pixel = bitmap.colorAt(x: bitmap.pixelsWide / 2, y: y)?.usingColorSpace(.sRGB) else { return false }
            return min(pixel.redComponent, pixel.blueComponent) - pixel.greenComponent > 0.4
        }
        precondition(CGFloat(visibleRows.count) / window.backingScaleFactor >= 40, "应能看到长页底部的目标卡片")
        guard !above.visible && b.visible && spacer.visible else {
            print("长页顶部卡片已在屏幕外，应停止刷新")
            exit(1)
        }
        controller.session.isPinned = true
        guard !controller.reveal(moduleID: b.id, duration: .seconds(1)) else {
            print("自动提醒不应滚动已固定的页面")
            exit(1)
        }
        controller.session.isPinned = false
        layout.turnPage(by: -1)
        try? await Task.sleep(for: .milliseconds(80))
        precondition(controller.session.revealRequest == nil, "手动翻页后应结束临时定位")
        layout.setCurrentPage(0)
        move(outside)
        await settle(.compact)
        precondition(controller.session.revealRequest == nil && !spacer.visible)
        settings.leading = above.id
        try? await Task.sleep(for: .milliseconds(100))
        precondition(!above.visible, "仅显示图标时无需刷新卡片内容")
        click(-dx)
        await settle(.expanded)
        precondition(layout.currentPage == 2 && above.visible && !b.visible, "点图标应返回长页顶部")
        controller.hide()
        await settle(.compact)
        settings.trailing = a.id
        settings.leading = b.id
        click(dx)
        await settle(.expanded)
        precondition(layout.currentPage == 1 && controller.session.revealRequest?.moduleID == a.id)
        controller.hide()
        await settle(.compact)
        click(-dx)
        await settle(.expanded)
        precondition(layout.currentPage == 2 && controller.session.revealRequest?.moduleID == b.id)
        controller.hide()
        await settle(.compact)
        registry.setEnabled(false, for: b)
        click(-dx)
        await settle(.expanded)
        precondition(layout.currentPage == 0 && controller.session.revealRequest == nil, "停用或默认提示应打开记住的页")
        controller.hide()
        await settle(.compact)
        // 同页上下滚动只改变可见范围，临时撤销应保留到换页或主动收起。
        let shelfRoot = URL.temporaryDirectory.appending(path: suite)
        defer { try? FileManager.default.removeItem(at: shelfRoot) }
        let shelf = TextShelfModule(defaults: defaults, snapshot: ShelfSnapshot("text", directory: shelfRoot))
        shelf.options.restoreOnLaunch = false
        layout.setPageIndex(2, forModuleID: shelf.id)
        registry.register(shelf)
        registry.setEnabled(true, for: shelf)
        precondition(shelf.receiveText("布局测试"))
        controller.togglePreview(page: 2, moduleID: shelf.id)
        await settle(.expanded)
        precondition(!above.visible)
        shelf.remove(shelf.entries[0].id)
        precondition(shelf.canUndo)
        // 等移除动作把文字行替换为撤销按钮，再进行独立的滚动操作。
        try? await Task.sleep(for: .milliseconds(250))
        controller.togglePreview(page: 2, moduleID: above.id)
        for _ in 0..<30 where !above.visible { try? await Task.sleep(for: .milliseconds(40)) }
        guard above.visible, shelf.canUndo else {
            print("同页滚动到顶部时应保留文字暂存的撤销机会，顶部可见 \(above.visible)，可撤销 \(shelf.canUndo)，定位 \(controller.session.revealRequest?.moduleID ?? "无")")
            exit(1)
        }
        controller.togglePreview(page: 2, moduleID: shelf.id)
        try? await Task.sleep(for: .milliseconds(350))
        shelf.undoChange()
        precondition(!above.visible && shelf.entries.first?.text == "布局测试")
        shelf.remove(shelf.entries[0].id)
        layout.turnPage(by: -1)
        try? await Task.sleep(for: .milliseconds(200))
        precondition(!shelf.canUndo)
        controller.togglePreview()
        await settle(.compact)

        settings.alwaysShowCompact = false
        await settle(.hidden)
        precondition(!window.isVisible && !a.visible && !spacer.visible)
        move(NSPoint(x: x, y: g.triggerRect.midY))
        await settle(.compact)
        move(outside)
        await settle(.hidden)
        // 切换常驻开关应立即生效。关闭悬停时可点击，启用悬停后也可主动收起。
        settings.hoverMode = .off
        settings.alwaysShowCompact = true
        await settle(.compact)
        let topCenter = NSPoint(x: x, y: g.triggerRect.midY)
        move(topCenter)
        settings.hoverMode = .expand
        move(topCenter)
        await settle(.expanded)
        controller.hide()
        await settle(.compact)
        move(topCenter)
        try? await Task.sleep(for: .milliseconds(500))
        precondition(controller.mode == .compact, "手动收起后应等指针移开再展开")
        move(outside)
        settings.hoverMode = .peek
        if let other = NSScreen.screens.first(where: { $0 != screen }) {
            move(NSPoint(x: other.frame.midX, y: other.screenGeometry.triggerRect.midY))
            func onScreen(_ display: NSScreen) -> Bool {
                let windows = NSApp.windows.filter { $0.isVisible && $0.level == IslandWindowLevel.panel }
                return windows.count == 1 && windows[0].screen == display
            }
            for _ in 0..<60 where !onScreen(other) { try? await Task.sleep(for: .milliseconds(50)) }
            precondition(onScreen(other), "紧凑提示应跟随鼠标切换屏幕")
            // 从设置切换屏幕时，指针监视器可能还没收到新坐标。
            pointer.point = outside
            controller.togglePreview(page: 2, moduleID: shelf.id)
            await settle(.expanded)
            guard controller.session.revealRequest?.moduleID == shelf.id, !above.visible else {
                print("跨屏预览应保留目标并滚到长页底部")
                exit(1)
            }
            precondition(onScreen(screen) && controller.session.isPreviewing, "从当前屏幕预览时应保留预览状态")
            controller.togglePreview()
            await settle(.compact)
        }
        print("紧凑提示检查通过 · \(g.hasNotch ? "刘海屏" : "无刘海屏")、黑底、常驻、自动与手动定位、滚动、停用回退与收起")
    }
}
