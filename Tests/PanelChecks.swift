import AppKit
import SwiftUI

/// 集成检查会短暂显示真实的岛，用隔离偏好和项目内的文件引用，不合成任何系统鼠标事件。
@main
struct PanelChecks {
    @MainActor
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        Task { @MainActor in
            if CommandLine.arguments.contains("--layout") {
                await CompactPanelChecks.widthChecks()
                exit(0)
            }
            if CommandLine.arguments.contains("--notices") {
                await NoticePanelChecks.run()
                exit(0)
            }
            if CommandLine.arguments.contains("--module-settings") {
                await exerciseModuleSettings()
                exit(0)
            }
            do { try await PluginReviewChecks.run() }
            catch { print("模块预览失败 · \(error.localizedDescription)"); exit(1) }
            if CommandLine.arguments.contains("--plugin-review") { exit(0) }
            await CompactPanelChecks.run()
            if CommandLine.arguments.contains("--compact") { exit(0) }
            await NoticePanelChecks.run()
            await exerciseModuleSettings()
            await exerciseResize()
            await PagedCardChecks.run()
            await exercisePanel()
            exit(0)
        }
        app.run()
    }

    @MainActor
    private static func exerciseModuleSettings() async {
        let suite = "dev.notchbase.module-settings." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let registry = ModuleRegistry(defaults: defaults)
        let editor = ModuleEditor()
        let runtime = ModuleRuntime(registry: registry, editor: editor, settingsView: { module, content in
            AnyView(ModuleSettingsSheet(module: module, editorContent: content))
        }) { _, _, _ in false }
        runtime.connect()
        let module = SettingsProbe()
        registry.register(module)
        registry.present([module.id], page: [module.id])
        let open = ModuleRuntime.ActionKey(moduleID: module.id, actionID: "settings")
        precondition(runtime.perform(open))
        guard let panel = NSApp.windows.first(where: { $0.isVisible && $0.title == module.title + "设置" }) else {
            fatalError("未打开模块自己的设置窗口")
        }
        panel.alphaValue = 0
        try? await Task.sleep(for: .milliseconds(200))
        precondition(panel.frame.width <= 428, "独立窗口的设置表单重复留白")
        // 只向测试窗口投递默认按钮的回车键，不发送系统事件。
        let enter = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: panel.windowNumber, context: nil, characters: "\r", charactersIgnoringModifiers: "\r",
            isARepeat: false, keyCode: 36)!
        precondition(panel.performKeyEquivalent(with: enter))
        try? await Task.sleep(for: .milliseconds(200))
        precondition(!panel.isVisible && !editor.isEditing, "完成按钮未关闭设置窗口")
        precondition(runtime.perform(open) && editor.isEditing)
        registry.setEnabled(false, for: module)
        precondition(!editor.isEditing, "停用后应关闭设置窗口")
        print("卡片设置窗口通过 · 表单、完成、再次打开与停用")
    }

    @MainActor
    private static func exerciseResize() async {
        let suite = "dev.notchbase.resize-checks." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let shelves = URL.temporaryDirectory.appending(path: suite, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: shelves) }
        let settings = AppSettings(defaults: defaults)
        settings.hideDelay = 250
        let registry = ModuleRegistry(defaults: defaults)
        let layout = PageLayout(defaults: defaults)
        layout.setPageCount(2)
        BuiltInModules.register(in: registry, defaults: defaults, shelfDirectory: shelves)
        let pointer = TestPointer()
        let controller = NotchCoordinator(settings: settings, registry: registry, pageLayout: layout,
                                          pointerLocation: { pointer.point })
        controller.start(monitorPointer: false)
        defer { controller.stop() }
        controller.expand()
        try? await Task.sleep(for: .milliseconds(600))
        guard let window = NSApp.windows.first(where: { $0.isVisible && $0.delegate is FileDropController }),
              let host = window.contentView, let geometry = window.screen?.screenGeometry,
              let rect = geometry.panelRect(fitting: host.fittingSize) else { fatalError("缺少未固定面板") }
        func move(_ point: NSPoint) {
            pointer.point = point
            controller.handlePointerMove(point)
        }
        let low = NSPoint(x: rect.midX, y: rect.minY + 18)
        move(low)
        precondition(!window.ignoresMouseEvents && !controller.session.isPinned)
        layout.setCurrentPage(1)
        try? await Task.sleep(for: .milliseconds(1080))
        guard controller.mode == .expanded && window.isVisible else {
            print("失败 · 未移动指针，长页切到短页后面板被收起")
            exit(1)
        }
        precondition(window.ignoresMouseEvents && geometry.panelRect(fitting: host.fittingSize)?.contains(low) == false)
        let shorter = geometry.panelRect(fitting: host.fittingSize)!
        move(NSPoint(x: low.x + 2, y: low.y - 1))
        move(NSPoint(x: low.x, y: shorter.minY - 12))
        try? await Task.sleep(for: .milliseconds(340))
        precondition(controller.mode == .expanded && window.ignoresMouseEvents)
        move(NSPoint(x: low.x, y: shorter.minY + 12))
        precondition(!window.ignoresMouseEvents)
        // 只把滚动样本传给本次测试的协调器，不向系统投递事件。
        func scroll(_ x: Int32, _ phase: CGScrollPhase) {
            let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2,
                                wheel1: 0, wheel2: x, wheel3: 0)!
            event.setIntegerValueField(.scrollWheelEventScrollPhase, value: Int64(phase.rawValue))
            controller.handleScroll(NSEvent(cgEvent: event)!)
        }
        // 指针位于两页的重叠区域时，来回横扫得到相同的两个自然高度。
        scroll(65, .began)
        try? await Task.sleep(for: .milliseconds(420))
        precondition(geometry.panelRect(fitting: host.fittingSize) == rect && !window.ignoresMouseEvents)
        scroll(-65, .began)
        try? await Task.sleep(for: .milliseconds(420))
        precondition(geometry.panelRect(fitting: host.fittingSize) == shorter && !window.ignoresMouseEvents)
        layout.setCurrentPage(0)
        try? await Task.sleep(for: .milliseconds(420))
        move(low)
        scroll(-65, .began)
        precondition(layout.currentPage == 1, "横扫应触发翻页")
        // 正常缩放结束时，鼠标位于短页外也必须达到与直接切页相同的高度。
        try? await Task.sleep(for: .milliseconds(420))
        let current = geometry.panelRect(fitting: host.fittingSize)
        guard current == shorter, window.ignoresMouseEvents else {
            print("失败 · 横扫 420 ms 后面板高度为 \(current?.height ?? 0)，短页目标高度为 \(shorter.height)")
            exit(1)
        }
        // 同一手势的尾帧可能在面板缩短后才到达，不能当成用户在外部窗口重新滚动。
        scroll(-3, .changed)
        scroll(0, .ended)
        try? await Task.sleep(for: .milliseconds(620))
        precondition(controller.mode == .expanded && window.isVisible && window.ignoresMouseEvents)
        precondition(geometry.panelRect(fitting: host.fittingSize) == shorter)
        let menu = NSMenu()
        NotificationCenter.default.post(name: NSMenu.didBeginTrackingNotification, object: menu)
        NotificationCenter.default.post(name: NSMenu.didEndTrackingNotification, object: menu)
        try? await Task.sleep(for: .milliseconds(390))
        precondition(controller.mode == .expanded)
        controller.outsideInteraction()
        try? await Task.sleep(for: .milliseconds(800))
        precondition(controller.mode == .hidden && !window.isVisible)
        // 模块直接减少内容，不翻页。确认指针真的远离后仍按原延迟收起。
        controller.expand()
        try? await Task.sleep(for: .milliseconds(600))
        move(low)
        guard let shelf = registry.enabledModules.first(where: { $0 is FileShelfModule }) else { fatalError() }
        registry.setEnabled(false, for: shelf)
        try? await Task.sleep(for: .milliseconds(850))
        precondition(controller.mode == .expanded)
        move(NSPoint(x: low.x, y: low.y - 18))
        try? await Task.sleep(for: .milliseconds(800))
        precondition(controller.mode == .hidden)
        print("未固定面板通过 · 横扫同步收紧、手势尾帧、静止、回移、穿透、菜单、外部点击、动态缩短和主动离开")
    }

    private final class TestPointer {
        var point = NSPoint(x: -99999, y: -99999)
    }

    @MainActor
    private static func exercisePanel() async {
        let suite = "dev.notchbase.panel-checks." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let shelves = URL.temporaryDirectory.appending(path: suite, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: shelves) }
        let registry = ModuleRegistry(defaults: defaults)
        let layout = PageLayout(defaults: defaults)
        layout.setPageCount(2)
        BuiltInModules.register(in: registry, defaults: defaults, shelfDirectory: shelves)
        guard let shelf = registry.enabledModules.compactMap({ $0 as? FileShelfModule }).first
        else { fatalError("默认配置缺少文件中转") }
        let controller = NotchCoordinator(settings: AppSettings(defaults: defaults), registry: registry, pageLayout: layout)
        controller.start(monitorPointer: false)
        let target = shelf.id
        precondition(!controller.reveal(moduleID: "absent", duration: .seconds(1)))
        layout.setPageIndex(1, forModuleID: target)
        layout.rememberPage = true
        controller.togglePreview(page: 1)
        precondition(controller.session.isPreviewing && !controller.session.isPinned && layout.currentPage == 1)
        controller.togglePreview(page: 0)
        precondition(controller.session.isPreviewing && layout.currentPage == 0)
        controller.togglePreview(page: 1)
        controller.togglePreview(page: 1, moduleID: target)
        precondition(controller.session.isPreviewing && controller.session.revealRequest?.moduleID == target)
        controller.togglePreview(page: 1)
        try? await Task.sleep(for: .milliseconds(550))
        precondition(!controller.session.staysOpen && controller.mode == .hidden)
        controller.togglePreview()
        precondition(layout.currentPage == 0 && controller.session.isPreviewing)
        controller.session.isPinned = true
        precondition(!controller.session.isPreviewing && controller.session.isPinned)
        controller.togglePreview(page: 1)
        controller.togglePreview()
        precondition(controller.session.isPinned && !controller.session.isPreviewing && layout.currentPage == 0)
        // 设置窗口关闭通知只能结束临时预览，不能解除用户的图钉。
        let preferences = SettingsWindowController(
            settings: AppSettings(defaults: defaults), registry: registry,
            library: ModuleLibrary(registry: registry, defaults: defaults),
            pageLayout: layout, session: controller.session, launchAtLogin: LaunchAtLogin(), version: "test",
            onPreview: { controller.togglePreview(page: $0, moduleID: $1) }, onActions: {}, onQuit: {}
        )
        let closing = Notification(name: NSWindow.willCloseNotification)
        preferences.windowWillClose(closing)
        precondition(controller.session.isPinned && !controller.session.isPreviewing)
        controller.togglePreview(page: 1)
        preferences.windowWillClose(closing)
        precondition(controller.session.isPinned && !controller.session.isPreviewing && layout.currentPage == 0)
        controller.hide()
        controller.togglePreview(page: 1)
        preferences.windowWillClose(closing)
        precondition(!controller.session.staysOpen)
        controller.showPinned()
        layout.rememberPage = false
        precondition(!controller.reveal(moduleID: target, duration: .seconds(1)))
        precondition(controller.reveal(moduleID: target, duration: .seconds(1), userSelected: true))
        precondition(layout.currentPage == 1 && controller.session.isPinned)
        controller.hide()
        layout.setPageIndex(0, forModuleID: target)
        layout.setCurrentPage(0)
        controller.showPinned(.compact)
        try? await Task.sleep(for: .milliseconds(520))
        controller.expand()
        try? await Task.sleep(for: .milliseconds(550))

        guard let window = NSApp.windows.first(where: { $0.isVisible && $0.delegate is FileDropController }),
              let host = window.contentView, let drop = window.delegate as? FileDropController
        else { fatalError("找不到已注册投放的岛窗口") }
        precondition(!window.canBecomeKey && window.level == IslandWindowLevel.panel)
        precondition(window.level.rawValue < Int(CGWindowLevelForKey(.draggingWindow)))

        let root = NSMenu()
        let child = NSMenu()
        for menu in [root, child] {
            NotificationCenter.default.post(name: NSMenu.didBeginTrackingNotification, object: menu)
        }
        NotificationCenter.default.post(name: NSMenu.didEndTrackingNotification, object: child)
        precondition(controller.isTrackingMenu)
        NotificationCenter.default.post(name: NSMenu.didEndTrackingNotification, object: root)
        precondition(!controller.isTrackingMenu)

        // 模拟窗口库在换屏时恢复默认层级。此通知仅在测试进程中发出。
        window.level = .screenSaver
        NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: window)
        try? await Task.sleep(for: .milliseconds(90))
        precondition(window.level == IslandWindowLevel.panel, "换屏后的层级盖住了拖动图像")

        let sender = TestDrag()
        sender.draggingDestinationWindow = window
        sender.draggingLocation = .init(x: window.frame.width / 2, y: window.frame.height - 105)
        let files = ["README.md", "docs", "Tests", "Package.swift"].map { URL(fileURLWithPath: $0).standardizedFileURL }
        defer { sender.draggingPasteboard.releaseGlobally() }
        precondition(sender.draggingPasteboard.writeObjects(files as [NSURL]))
        precondition(drop.draggingEntered(sender) == .copy && controller.session.dropPrompt != nil)
        precondition(drop.prepareForDragOperation(sender))
        try? await Task.sleep(for: .milliseconds(210))
        precondition(drop.performDragOperation(sender))
        try? await Task.sleep(for: .milliseconds(430))
        precondition(shelf.files.map(\.path) == files.map(\.path))

        func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
        let sources = descendants(host).compactMap { $0 as? FileDragSourceView }
        var hits = Set<Int>()
        for source in sources {
            let p = source.convert(NSPoint(x: source.bounds.midX, y: source.bounds.midY), to: host.superview)
            if host.hitTest(p) === source, source.session === controller.session { hits.insert(source.urls.count) }
        }
        precondition(hits.contains(1) && hits.contains(files.count), "文件行或批量拖出区域无法命中")
        window.ignoresMouseEvents = false
        controller.session.isExporting = true
        precondition(window.ignoresMouseEvents && controller.session.isPinned)
        controller.session.isExporting = false

        let height = host.fittingSize.height
        layout.setCurrentPage(1)
        try? await Task.sleep(for: .milliseconds(440))
        precondition(host.fittingSize.height < height)
        layout.setCurrentPage(0)
        try? await Task.sleep(for: .milliseconds(440))
        precondition(abs(host.fittingSize.height - height) < 1)
        let start = ContinuousClock.now
        controller.hide()
        precondition(window.ignoresMouseEvents, "收起时应立即交还鼠标事件")
        // 先检查同步穿透，再等待主线程实际回收窗口。繁忙桌面上多个定时器可能同时就绪。
        while (controller.mode != .hidden || window.isVisible) && start.duration(to: .now) < .milliseconds(1500) {
            try? await Task.sleep(for: .milliseconds(16))
        }
        let elapsed = start.duration(to: .now)
        precondition(controller.mode == .hidden && !window.isVisible,
                     "未完成回收，耗时 \(elapsed)，模式 \(controller.mode)，可见 \(window.isVisible)")
        print("窗口回收通过 · 立即穿透，窗口关闭与状态同步耗时 \(elapsed)")

        // 若每个请求都等完库的 400 ms 固定等待，最后一次收起会明显滞后。
        for _ in 0..<2 {
            controller.showPinned(.compact)
            try? await Task.sleep(for: .milliseconds(90))
            controller.expand()
            try? await Task.sleep(for: .milliseconds(60))
            controller.hide()
            try? await Task.sleep(for: .milliseconds(560))
            precondition(controller.mode == .hidden && !NSApp.windows.contains(where: { $0.isVisible }),
                         "快速收起超时，模式 \(controller.mode)，可见窗口 \(NSApp.windows.filter(\.isVisible).map { String(describing: type(of: $0)) })")
        }

        controller.showPinned()
        try? await Task.sleep(for: .milliseconds(520))
        controller.hide()
        try? await Task.sleep(for: .milliseconds(80))
        controller.showPinned()
        try? await Task.sleep(for: .milliseconds(950))
        let visible = NSApp.windows.filter { $0.isVisible }
        precondition(controller.mode == .expanded && visible.count == 1 && visible[0].level == IslandWindowLevel.panel)
        controller.hide()
        try? await Task.sleep(for: .milliseconds(550))
        precondition(controller.mode == .hidden && !NSApp.windows.contains(where: { $0.isVisible }))
        // 只构造本进程菜单，不创建菜单栏图标。菜单打开前须读取最新的模块状态。
        let runtime = ModuleRuntime(registry: registry, editor: ModuleEditor()) { _, _, _ in false }
        runtime.connect()
        let status = StatusItemController(coordinator: controller, runtime: runtime,
                                          settings: AppSettings(defaults: defaults), onOpenSettings: {})
        let menu = status.menu
        status.menuNeedsUpdate(menu)
        precondition(menu.item(withTitle: shelf.title)?.submenu?.item(withTitle: "添加文件或文件夹…") != nil)
        precondition(menu.item(withTitle: "快捷操作") == nil)
        precondition(registry.remove(shelf))
        status.menuNeedsUpdate(menu)
        precondition(menu.item(withTitle: shelf.title) == nil && menu.item(withTitle: "设置…") != nil)
        precondition(registry.restore(shelf.id))
        status.menuNeedsUpdate(menu)
        precondition(menu.items.filter { $0.title == shelf.title }.count == 1)
        controller.stop()
        precondition(!controller.reveal(moduleID: target, duration: .seconds(2)))
        await exercisePageMenu(defaults: defaults, registry: registry, layout: layout)
        print("窗口检查通过 · 同页结束预览、关设置、保留图钉、菜单跟踪与恢复、层级、换屏后层级恢复、模拟交付、单项与批量命中、拖出穿透、分页高度、快速开合与中途重开")
    }

    /// 页数菜单会继承整个设置窗口的样式。直接测试 PageLayout 无法发现菜单项变灰。
    @MainActor
    private static func exercisePageMenu(defaults: UserDefaults, registry: ModuleRegistry, layout: PageLayout) async {
        layout.setPageCount(1)
        let root = SettingsView(
            settings: AppSettings(defaults: defaults), registry: registry,
            library: ModuleLibrary(registry: registry, defaults: defaults),
            pageLayout: layout, session: PanelSession(), launchAtLogin: LaunchAtLogin(), version: "test",
            onPreview: { _, _ in }, onActions: {}, onQuit: {}
        )
        let window = NSWindow(contentViewController: NSHostingController(rootView: root))
        window.setContentSize(NSSize(width: 738, height: 524))
        window.alphaValue = 0
        window.orderBack(nil)
        defer { window.orderOut(nil) }

        func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
        func select(_ title: String, from control: String? = nil, in container: NSWindow? = nil) async {
            try? await Task.sleep(for: .milliseconds(320))
            let label = control ?? "\(layout.pageCount) 页"
            guard let host = (container ?? window).contentView,
                  let button = descendants(host).compactMap({ $0 as? NSPopUpButton }).first(where: {
                      $0.title == label && $0.isEnabled
                  }) else { fatalError("找不到设置菜单 \(label)") }
            // SwiftUI 在弹出时才生成菜单项。只结束本进程的跟踪，不发送系统鼠标事件。
            let dismiss = Timer(timeInterval: 0.04, repeats: false) { _ in
                MainActor.assumeIsolated { button.menu?.cancelTrackingWithoutAnimation() }
            }
            RunLoop.main.add(dismiss, forMode: .eventTracking)
            button.performClick(nil)
            dismiss.invalidate()
            guard let menu = button.menu, let item = menu.item(withTitle: title), item.isEnabled else {
                print("设置菜单不可选 · \(label) · \(title)")
                exit(1)
            }
            menu.performActionForItem(at: menu.index(of: item))
        }
        await select("2 页")
        precondition(layout.pageCount == 2)
        await select("3 页")
        precondition(layout.pageCount == 3)
        await select("记住上次浏览的页面")
        let module = registry.enabledModules[0]
        await select("\(module.title) · 第 1 页", from: "移入模块")
        let movedTo = layout.pageIndex(forModuleID: module.id)
        precondition(movedTo > 0 && layout.modulesByPage(in: registry)[movedTo].count == 1)
        await select("第 1 页", from: "第 \(movedTo + 1) 页")
        let restored = PageLayout(defaults: defaults)
        precondition(restored.pageCount == 3 && restored.rememberPage)
        precondition(restored.modulesByPage(in: registry).map(\.count) == [registry.enabledIDs.count, 0, 0])
        // 入口显示和首选终端分属两组，仅渲染第一组时不会有终端选择器。
        let quick = QuickAccessModule(defaults: defaults)
        let sheet = NSWindow(contentViewController: NSHostingController(rootView: ModuleSettingsSheet(module: quick)))
        sheet.alphaValue = 0
        sheet.orderBack(nil)
        defer { sheet.orderOut(nil) }
        try? await Task.sleep(for: .milliseconds(250))
        let selectors = descendants(sheet.contentView!).compactMap { $0 as? NSPopUpButton }
        precondition(selectors.contains { $0.title == quick.preferredTerminal.title }, "模块设置缺失首选终端")
        await select("5 项", from: "3 项", in: sheet)
        precondition(quick.pageSize == 5 && QuickAccessModule(defaults: defaults).pageSize == 5)
        await select("10 项", from: "5 项", in: sheet)
        precondition(quick.pageSize == 10 && quick.options.showsShortcuts)
        quick.restoreDefaults()
        precondition(quick.pageSize == 3)
        print("设置检查通过 · 原生菜单增加页数、记忆开关、空页移入、跨页重新分组与持久化、常用入口页大小和恢复")
    }
}
