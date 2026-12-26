import AppKit
import Combine
import DynamicNotchKit
import SwiftUI

/// 刘海面板的状态机。
///
/// DynamicNotchKit 负责绘制面板和播放动画。协调器管理显示时机和鼠标交互范围。
/// 展开和收起按队列执行，收起后释放面板窗口。窗口包含透明区域，指针移出面板
/// 外形时，点击会穿透到下方应用。
@MainActor
final class NotchCoordinator: ObservableObject {
    typealias Mode = PanelMode

    /// 面板当前的实际状态。
    @Published private(set) var mode: Mode = .hidden

    /// 面板上的右键菜单（由组合根注入）。
    var contextMenuProvider: (() -> NSMenu?)?
    /// 面板上“设置”按钮的回调（由组合根注入）。
    var openSettingsHandler: (() -> Void)?

    private let pointerLocation: @MainActor () -> NSPoint
    private let settings: AppSettings
    private let registry: ModuleRegistry
    private let pageLayout: PageLayout

    private var screens: [NSScreen] = []
    private var catalog = DisplayCatalog(displays: [])
    private var currentScreen: Int?
    private var targetScreen: NSScreen? { currentScreen.map { screens[$0] } }
    private var geometry: ScreenGeometry? { currentScreen.map { catalog.displays[$0].geometry } }
    private var desiredMode: Mode { panel.desiredMode }
    /// 面板外形在屏幕坐标系里的矩形（留了余量）。窗口还没创建时为 nil。
    private var panelRect: NSRect?
    /// 面板出现后指针是否进入过面板。菜单展开的面板要等指针进过面板再移开才收起。
    private var pointerEnteredPanel = false
    /// 手动收起时若指针仍在刘海上，等指针移出后再恢复悬停响应。
    private var hoverSuppressed = false
    let session = PanelSession()
    private let notices: NoticeDisplay
    var noticeQueue: NoticeQueue { notices.queue }
    private var showsNotice: Bool { noticeQueue.current != nil && !noticeQueue.isPaused }
    private var showsResult: Bool { showsNotice && noticeQueue.current?.kind == .result }
    private var borrowedCompact = false
    private var dragging = false
    private var changingWindow = false
    private var announcedNotice: UUID?

    var noticeMenuEntry: (id: UUID, title: String)? {
        guard let item = noticeQueue.current else { return nil }
        if item.isSummary { return (item.id, "离开期间") }
        guard let module = registry.enabledModules.first(where: { $0.id == item.source }) else { return nil }
        return (item.id, module.title)
    }
    // 等布局报告卡片进入视口，再启动可见期间的工作。
    private var visibleCards = Set<String>()
    private lazy var fileDrop = FileDropController(session: session, resolve: { [weak self] in
        guard let self else { return nil }
        return FileTransfer.receiver(in: self.registry, layout: self.pageLayout)
    }, resolveText: { [weak self] in
        guard let self else { return nil }
        return FileTransfer.textReceiver(in: self.registry, layout: self.pageLayout)
    }, onEnd: { [weak self] id in self?.finishDrop(deliveredTo: id) })
    private var trackingMenus: Set<ObjectIdentifier> = []
    var isTrackingMenu: Bool { !trackingMenus.isEmpty }
    private var holdsPanel: Bool { isTrackingMenu || session.staysOpen || session.isExporting || fileDrop.isActive || revealTask != nil }
    private var revealTask: Task<Void, Never>?
    private var pageBeforePreview = 0
    private var swipeOrigin: NSPoint?
    private var hoverTask: Task<Void, Never>?

    private var swipe = PageSwipe()
    private var pointerReturn = PanelPointerReturn()
    private var hideTask: Task<Void, Never>?
    private var screenRefreshTask: Task<Void, Never>?
    private var accessibilityObserver: AnyCancellable?
    private var subscriptions: Set<AnyCancellable> = []
    private var updateScheduled = false
    private var isRunning = false
    private var hasStopped = false

    private lazy var panel: PanelWindowDriver = {
        let registry = self.registry
        let settings = self.settings
        let session = self.session
        let notices = self.notices
        let pageLayout = self.pageLayout
        let openSlot: (CompactSide) -> Void = { [weak self] in self?.openCompactSlot($0) }
        let wing: (CompactSide) -> AnyView = { side in
            AnyView(CompactNoticeSlot(display: notices, side: side) {
                CompactSlotView(registry: registry, settings: settings, side: side, session: session, onPress: openSlot)
            }.onGeometryChange(for: CGSize.self, of: \.size) { _ in session.compactDidResize() })
        }
        return PanelWindowDriver(DynamicNotch(hoverBehavior: [], style: .auto) {
            AnyView(
                NotchPanelView(
                    registry: registry,
                    pageLayout: pageLayout,
                    session: session,
                    notices: notices,
                    settings: settings,
                    onCompactPress: openSlot,
                    onOpenSettings: { [weak self] in self?.openSettingsHandler?() },
                    onCollapse: { [weak self] in self?.hide() },
                    onResize: { [weak self] in self?.contentDidResize() }
                )
            )
        } compactLeading: {
            wing(.leading)
        } compactTrailing: {
            wing(.trailing)
        })
    }()

    private lazy var pointerMonitor = PointerMonitor(
        onMove: { [weak self] point, dragging in self?.handlePointerMove(point, dragging: dragging) },
        onLocalClick: { [weak self] event in self?.handleLocalClick(event) },
        onExternalPress: { [weak self] in self?.outsideInteraction() },
        onScroll: { [weak self] event in self?.handleScroll(event) }
    )

    init(settings: AppSettings, registry: ModuleRegistry, pageLayout: PageLayout,
         noticeQueue: NoticeQueue = NoticeQueue(),
         pointerLocation: @escaping @MainActor () -> NSPoint = { NSEvent.mouseLocation }) {
        self.pointerLocation = pointerLocation
        self.settings = settings
        self.registry = registry
        self.pageLayout = pageLayout
        notices = NoticeDisplay(queue: noticeQueue)
    }

    // MARK: - 对外接口

    func start(monitorPointer: Bool = true) {
        guard !isRunning, !hasStopped else { return }
        isRunning = true
        notices.onChange = { [weak self] in self?.updateNotice() }
        noticeQueue.onResultBurst = { [weak settings] in
            if settings?.noticeSound == true { NSSound.beep() }
        }
        notices.open = { [weak self] id in self?.openNotice(id) }
        notices.toggleRecent = { [weak self] in self?.toggleRecentNotices() }
        notices.openRecord = { [weak self] in self?.openRecentNotice($0) }
        settings.didMuteNotices = { [weak self] id in
            if let id { self?.noticeQueue.remove(source: id) }
            else { self?.noticeQueue.clear() }
        }
        refreshDisplays()
        session.compactDidResize = { [weak self] in self?.contentDidResize() }
        session.cardVisibility = { [weak self] id, visible in
            guard let self, desiredMode == .expanded else { return }
            let changed = visible ? visibleCards.insert(id).inserted : visibleCards.remove(id) != nil
            if changed { scheduleModuleUpdate() }
        }
        panel.configure()
        panel.onWindowRestored = { [weak self] in
            guard let self else { return }
            refreshPanelRect()
            updateWindowInteractivity(pointer: pointerLocation())
        }
        if monitorPointer { pointerMonitor.start() }

        // 原生菜单常常伸出面板边界。最后一个子菜单关闭后，才按指针位置重新计时。
        let center = NotificationCenter.default
        center.publisher(for: NSMenu.didBeginTrackingNotification)
            .sink { [weak self] note in
                guard let self, let menu = note.object as? NSMenu else { return }
                self.trackingMenus.insert(ObjectIdentifier(menu))
                self.noticeQueue.setPaused(true, reason: "menu")
                self.swipeOrigin = nil
                self.cancelScheduledHide()
            }.store(in: &subscriptions)
        center.publisher(for: NSMenu.didEndTrackingNotification)
            .sink { [weak self] note in
                guard let self, let menu = note.object as? NSMenu,
                      self.trackingMenus.remove(ObjectIdentifier(menu)) != nil, !self.isTrackingMenu else { return }
                self.noticeQueue.setPaused(false, reason: "menu")
                if self.borrowedCompact { self.notices.schedule() }
                Task { @MainActor [weak self] in
                    guard let self, self.isRunning, !self.isTrackingMenu, self.desiredMode != .hidden else { return }
                    self.resumePointerTracking()
                }
            }.store(in: &subscriptions)

        let workspace = NSWorkspace.shared.notificationCenter
        center.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .sink { [weak self] _ in Task { @MainActor in self?.handleScreenChange() } }
            .store(in: &subscriptions)
        for (begin, end, reason) in [
            (NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification, "sleep"),
            (NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification, "screenSleep")
        ] {
            workspace.publisher(for: begin).sink { [weak self] _ in
                Task { @MainActor in
                    self?.noticeQueue.setPaused(true, reason: reason)
                    self?.prepareForSleep()
                }
            }.store(in: &subscriptions)
            workspace.publisher(for: end).sink { [weak self] _ in
                Task { @MainActor in
                    self?.noticeQueue.setPaused(false, reason: reason)
                    self?.handleScreenChange()
                }
            }.store(in: &subscriptions)
        }
        observeNoticeInterruptions()
        settings.$display.removeDuplicates().dropFirst()
            .sink { [weak self] _ in Task { @MainActor in self?.handleScreenChange() } }
            .store(in: &subscriptions)

        settings.$hoverMode.removeDuplicates().dropFirst()
            .sink { [weak self] _ in self?.handleHoverModeChange() }
            .store(in: &subscriptions)
        settings.$alwaysShowCompact.removeDuplicates().dropFirst()
            .sink { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, self.desiredMode != .expanded else { return }
                    self.show(self.restMode)
                }
            }.store(in: &subscriptions)

        session.$isExporting.dropFirst().sink { [weak self] exporting in
            guard let self else { return }
            self.noticeQueue.setPaused(exporting, reason: "export")
            self.swipeOrigin = nil
            if exporting {
                self.pointerReturn.cancel()
                self.cancelScheduledHide()
                // 库的透明窗口覆盖半屏宽。导出期间必须把其下方的投放目标交还给系统。
                self.panel.window?.ignoresMouseEvents = true
            } else {
                // @Published 在写入前发送，下一轮再取最终位置。
                Task { @MainActor [weak self] in self?.resumePointerTracking() }
            }
        }.store(in: &subscriptions)

        accessibilityObserver = NSWorkspace.shared.notificationCenter
            .publisher(for: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification)
            .sink { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.panel.configure()
                    self?.notices.schedule()
                }
            }

        // @Published 在写入前发通知。合并同一轮的布局和配置变化后读取最终值。
        for changes in [pageLayout.objectWillChange, registry.objectWillChange, settings.objectWillChange] {
            changes.sink { [weak self] _ in self?.scheduleModuleUpdate() }
                .store(in: &subscriptions)
        }
        if settings.alwaysShowCompact { show(.compact) }
        if noticeQueue.current != nil { notices.schedule() }
    }

    private func observeNoticeInterruptions() {
        // 切换用户、锁屏及显示器休眠可能重叠。每个原因只解除自己的暂停。
        let workspace = NSWorkspace.shared.notificationCenter
        let distributed = DistributedNotificationCenter.default()
        for (center, begin, end, reason) in [
            (workspace, NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.sessionDidBecomeActiveNotification, "session"),
            (distributed, Notification.Name("com.apple.screenIsLocked"), Notification.Name("com.apple.screenIsUnlocked"), "lock")
        ] {
            center.publisher(for: begin).merge(with: center.publisher(for: end)).sink { [weak self] note in
                let paused = note.name == begin
                Task { @MainActor in self?.noticeQueue.setPaused(paused, reason: reason) }
            }.store(in: &subscriptions)
        }
        NSApp.publisher(for: \.currentSystemPresentationOptions, options: [.initial, .new])
            .map { $0.contains(.fullScreen) }.removeDuplicates()
            .sink { [weak self] fullScreen in self?.noticeQueue.setPaused(fullScreen, reason: "fullScreen") }
            .store(in: &subscriptions)
        session.$dropPrompt.map { $0 != nil }.removeDuplicates()
            .sink { [weak self] active in self?.noticeQueue.setPaused(active, reason: "drop") }
            .store(in: &subscriptions)
    }

    func stop() {
        guard isRunning else { return }
        isRunning = false
        settings.didMuteNotices = nil
        noticeQueue.onResultBurst = nil
        notices.stop()
        hasStopped = true
        pointerMonitor.stop()
        subscriptions.removeAll()
        trackingMenus.removeAll()
        accessibilityObserver = nil
        screenRefreshTask?.cancel()
        pointerReturn.cancel()
        cancelScheduledHide()
        cancelHover()
        cancelReveal()
        panel.stop()
        fileDrop.attach(to: nil, rect: nil)
        fileDrop.cancel()
        session.revealRequest = nil
        session.isPinned = false
        session.isPreviewing = false
        registry.present([])
        mode = .hidden
    }

    /// 展开面板。
    func expand() {
        show(.expanded)
    }

    /// 快捷操作短暂定位到卡片，保留固定状态和浏览记录，优先处理正在进行的拖动。
    func reveal(moduleID: String, duration: Duration, userSelected: Bool = false) -> Bool {
        guard isRunning, registry.enabledIDs.contains(moduleID), !session.isExporting, !fileDrop.isActive,
              !screens.isEmpty else { return false }
        // 自动提醒只在空闲桌面短暂展开，已打开的页面保持原来的位置和滚动进度。
        if !userSelected {
            guard desiredMode != .expanded, !holdsPanel, NSApp.keyWindow == nil,
                  NSApp.modalWindow == nil, !NSApp.currentSystemPresentationOptions.contains(.fullScreen) else { return false }
        }
        cancelReveal()
        cancelScheduledHide()
        setRecent(false)
        pageLayout.reveal(moduleID)
        show(.expanded, preservePage: true)
        session.revealRequest = .init(moduleID: moduleID)
        pointerEnteredPanel = true
        revealTask = Task { [weak self] in
            try? await Task.sleep(for: duration)
            guard !Task.isCancelled, let self else { return }
            cancelReveal()
            if !holdsPanel && !shouldStayOpen(at: pointerLocation()) { show(restMode) }
        }
        return true
    }

    private func cancelReveal() {
        revealTask?.cancel()
        revealTask = nil
    }

    /// 普通收起回到用户选择的状态。休眠、换屏或退出始终释放窗口。
    private var restMode: Mode { settings.alwaysShowCompact || showsNotice ? .compact : .hidden }

    private func updateNotice() {
        guard isRunning else { return }
        if showsNotice && desiredMode == .hidden { show(.compact) }
        if showsNotice && desiredMode == .compact {
            // 常驻模式下窗口没有切换，首次覆盖时仍需停掉两个指示的可见期工作。
            if !borrowedCompact {
                borrowedCompact = true
                registry.present([])
                cancelScheduledHide()
            }
        } else if borrowedCompact && (settings.alwaysShowCompact ||
                                     (!fileDrop.isActive && !session.isExporting && !isTrackingMenu)) {
            borrowedCompact = false
            if desiredMode == .compact {
                if settings.alwaysShowCompact { scheduleModuleUpdate() }
                else { show(.hidden) }
            }
        }
        if desiredMode == .compact && panel.resultStrip != (showsResult && session.compactSplit) {
            show(.compact, anchored: true)
        }
        let banner = desiredMode == .expanded && showsResult
        if session.showsResultBanner != banner { session.showsResultBanner = banner }
        let source = noticeQueue.current?.source
        let module = registry.enabledModules.first { $0.id == source }
        let ready = !changingWindow && mode == desiredMode && mode != .hidden && panel.window != nil
        let width = session.compactSplit ? min(300, session.cardWidthLimit) : session.compactAvailable.width
        notices.update(module: module, title: desiredMode == .expanded,
                       compact: showsResult ? NoticeDisplay.bannerContent(width: width) : session.compactAvailable,
                       split: session.compactSplit && !showsResult, ready: ready)
        if ready, let current = notices.visible, current.item.id != announcedNotice {
            announcedNotice = current.item.id
            if NSWorkspace.shared.isVoiceOverEnabled {
                NSAccessibility.post(element: NSApplication.shared, notification: .announcementRequested,
                                     userInfo: [.announcement: current.label, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
            }
        }
    }

    /// 只消费刚才看到的通知。来源可能在用户点击前换页、移除或重新启用。
    func openNotice(_ id: UUID) {
        noticeQueue.tick()
        guard isRunning, showsNotice, let item = noticeQueue.current, item.id == id,
              !fileDrop.isActive, !session.isExporting,
              targetScreen != nil else { return }
        if item.isSummary {
            cancelReveal()
            show(.expanded, anchored: true, preservePage: true)
            setRecent(true)
            pointerEnteredPanel = true
            noticeQueue.consume(id)
            return
        }
        guard registry.enabledIDs.contains(item.source) else { return }
        showSource(item.source)
        noticeQueue.consume(id)
    }

    func toggleRecentNotices() {
        guard isRunning, desiredMode == .expanded, !fileDrop.isActive, !session.isExporting else { return }
        setRecent(!session.showsRecent)
    }

    private func setRecent(_ visible: Bool) {
        guard session.showsRecent != visible else { return }
        session.showsRecent = visible
        noticeQueue.setPaused(visible, reason: "recent")
        if visible {
            cancelScheduledHide()
            visibleCards.removeAll(keepingCapacity: true)
        }
        scheduleModuleUpdate()
    }

    func openRecentNotice(_ id: UUID) {
        guard isRunning, session.showsRecent, !fileDrop.isActive, !session.isExporting,
              let record = noticeQueue.recent.first(where: { $0.id == id }),
              registry.enabledIDs.contains(record.item.source), targetScreen != nil else { return }
        noticeQueue.openRecord(id)
        setRecent(false)
        showSource(record.item.source)
    }

    private func showSource(_ id: String) {
        cancelReveal()
        cancelScheduledHide()
        pageLayout.reveal(id)
        show(.expanded, anchored: true, preservePage: true)
        session.revealRequest = .init(moduleID: id)
        pointerEnteredPanel = true
    }

    func hide() {
        session.isPinned = false
        show(restMode)
    }

    /// 展开或收起（菜单栏用）。
    func toggle() {
        desiredMode == .expanded ? hide() : expand()
    }

    /// 设置窗口打开期间复用面板预览各页，保留固定状态和浏览记录。
    func togglePreview(page: Int? = nil, moduleID: String? = nil) {
        guard isRunning, !screens.isEmpty else { return }
        setRecent(false)
        if session.isPreviewing, moduleID == nil, page == nil || page == pageLayout.currentPage {
            session.isPreviewing = false
            if session.isPinned {
                pageLayout.revealPage(pageBeforePreview)
            } else if !session.isExporting && !fileDrop.isActive {
                hide()
            }
            return
        }
        guard !session.isExporting, !fileDrop.isActive else { return }
        if !session.isPreviewing { pageBeforePreview = pageLayout.currentPage }
        cancelReveal()
        cancelScheduledHide()
        session.isPreviewing = true
        if let page { pageLayout.revealPage(page) }
        show(.expanded, preservePage: page != nil)
        session.revealRequest = moduleID.map { .init(moduleID: $0) }
    }

    /// 启动参数和窗口测试使用的固定展示。
    func showPinned(_ mode: Mode = .expanded) {
        session.isPinned = true
        show(mode)
    }

    private func scheduleModuleUpdate() {
        guard desiredMode != .hidden || fileDrop.isActive, !updateScheduled else { return }
        updateScheduled = true
        Task { [weak self] in
            guard let self else { return }
            self.updateScheduled = false
            guard self.isRunning else { return }
            self.fileDrop.refreshTargets()
            if let id = self.session.revealRequest?.moduleID, !self.registry.enabledIDs.contains(id)
                || self.pageLayout.currentPage != self.pageLayout.pageIndex(forModuleID: id) {
                self.cancelReveal()
                self.session.revealRequest = nil
                self.reconcilePointerAfterSettle()
            }
            self.updateModules()
        }
    }

    private func updateModules() {
        switch desiredMode {
        case .hidden:
            registry.present([])
        case .compact:
            if showsNotice { registry.present([]); return }
            let ids = CompactContent.arrange(registry: registry, settings: settings, session: session)
            registry.present(ids)
        case .expanded:
            if session.showsRecent { registry.present([]); return }
            let page = Set(pageLayout.visibleModules(in: registry).map(\.id))
            visibleCards.formIntersection(page)
            registry.present(visibleCards, page: page)
        }
    }

    // MARK: - 状态切换

    private func show(_ target: Mode, anchored: Bool = false, retiring: Bool = false, preservePage: Bool = false) {
        guard isRunning else { return }
        // 菜单、设置预览等手动唤起也要取当时的鼠标位置。投放保留接收窗口所在屏。
        if desiredMode != .expanded, target != .hidden, !anchored {
            let next = catalog.resolve(settings.display, at: pointerLocation())
            if desiredMode == .compact, next != currentScreen {
                let previewing = session.isPreviewing
                show(.hidden, retiring: true)
                session.isPreviewing = previewing
            }
            selectScreen(next)
        }
        guard let resolved = target.resolved(on: geometry) else { return }
        let resultStrip = resolved == .compact && showsResult && geometry?.hasNotch == true
        guard desiredMode != resolved || panel.resultStrip != resultStrip else { return }

        changingWindow = true
        noticeQueue.awaitReadability()
        cancelHover()
        pointerReturn.cancel()
        if resolved == .expanded && !preservePage { pageLayout.beginPresentation() }
        if resolved != .expanded {
            setRecent(false)
            visibleCards.removeAll(keepingCapacity: true)
            session.isPreviewing = false
            cancelReveal()
            session.revealRequest = nil
            fileDrop.attach(to: nil, rect: nil)
            fileDrop.cancel()
            swipeOrigin = nil
            swipe = PageSwipe()
            panelRect = nil
        }
        pointerEnteredPanel = false
        hoverSuppressed = resolved != .expanded && desiredMode == .expanded && isHoverTarget(pointerLocation())
        cancelScheduledHide()
        Log.debug("request \(resolved)")

        panel.submit(resolved, on: targetScreen, retiring: retiring, resultStrip: resultStrip, willShow: { [weak self] in
            guard let self else { return }
            let compact = resolved == .compact && (self.geometry?.hasNotch == false || resultStrip)
            if self.session.floatingCompact != compact { self.session.floatingCompact = compact }
            self.syncInteractivityWhenWindowAppears()
        }, settled: { [weak self] in
            guard let self else { return }
            mode = resolved
            changingWindow = false
            if noticeQueue.current != nil { notices.schedule() }
            if resolved == .hidden {
                panelRect = nil
                updateModules()
            } else {
                refreshPanelRect()
                updateWindowInteractivity(pointer: pointerLocation())
                reconcilePointerAfterSettle()
            }
            Log.debug("settled \(resolved) panelRect=\(String(describing: panelRect)) window=\(panel.window != nil)")
        })
        if resolved != .hidden { updateModules() }
        if noticeQueue.current != nil { notices.schedule() }
    }

    // MARK: - 指针

    func handlePointerMove(_ point: NSPoint, dragging: Bool = false) {
        if dragging != self.dragging {
            self.dragging = dragging
            noticeQueue.setPaused(dragging, reason: "drag")
        }
        guard !isTrackingMenu, !session.isExporting, !fileDrop.isActive else { return }
        if settings.display == .followPointer {
            let next = catalog.nextTarget(at: point, current: currentScreen, visible: desiredMode != .hidden,
                                          pinned: holdsPanel || (settings.hoverMode == .off && desiredMode == .expanded),
                                          dragging: dragging)
            if next != currentScreen {
                if desiredMode != .hidden { show(.hidden, retiring: true) }
                selectScreen(next)
                if restMode == .compact { show(.compact, anchored: true) }
            }
        }
        guard let geometry else { return }
        if dragging {
            pointerReturn.cancel()
            cancelHover()
            if prepareDrop(at: point, geometry: geometry) { return }
            // 拖动普通窗口或选中文本经过刘海时不弹出面板。
            if desiredMode == .hidden { return }
        }

        // 关闭途中如果指针重新进入，也要记录下一次唤起，不要求再移动一次。
        switch desiredMode {
        case .hidden:
            if settings.hoverMode != .off { handleHover(at: point) }
        case .compact, .expanded:
            reconcilePointer(at: point)
            updateWindowInteractivity(pointer: point)
            if desiredMode == .compact && settings.hoverMode == .expand && !dragging && !holdsPanel {
                handleHover(at: point)
            }
        }
    }

    private func isHoverTarget(_ point: NSPoint) -> Bool {
        geometry?.isTriggered(by: point) == true || (desiredMode == .compact && panelRect?.contains(point) == true)
    }

    private func handleHover(at point: NSPoint) {
        guard isHoverTarget(point) else {
            cancelHover()
            hoverSuppressed = false
            return
        }
        guard !hoverSuppressed, hoverTask == nil else { return }
        if settings.hoverDelay == 0 {
            enterNotch()
        } else {
            hoverTask = Task { [weak self, delay = settings.hoverDelay] in
                try? await Task.sleep(for: .milliseconds(delay))
                guard !Task.isCancelled, let self else { return }
                self.hoverTask = nil
                guard self.isHoverTarget(self.pointerLocation()) else { return }
                self.enterNotch()
            }
        }
    }

    private func prepareDrop(at point: NSPoint, geometry: ScreenGeometry) -> Bool {
        let visible = desiredMode != .hidden
        guard visible || settings.hoverMode != .off else { return false }
        let rect = FileDropController.dropRect(geometry: geometry, panelRect: visible ? panelRect : nil)
        guard rect.insetBy(dx: -36, dy: -36).contains(point),
              FileTransfer.receiver(in: registry, layout: pageLayout) != nil
                || FileTransfer.textReceiver(in: registry, layout: pageLayout) != nil else { return false }
        if desiredMode == .expanded, let window = panel.window, let panelRect {
            fileDrop.attach(to: window, rect: panelRect)
            // 在进入面板之前打开命中，窗口的投放代理仍会检查岛的实际范围。
            window.ignoresMouseEvents = false
        } else {
            // 拖动专用粘贴板只作提前准备的提示。实际类型和地址始终来自 NSDraggingInfo。
            let nearNotch = geometry.triggerRect.insetBy(dx: -20, dy: -24).contains(point)
            guard nearNotch || (visible && panelRect?.contains(point) == true)
                || DropKind(types: NSPasteboard(name: .drag).types) == .files
                || (FileTransfer.textReceiver(in: registry, layout: pageLayout) != nil
                    && DropKind(types: NSPasteboard(name: .drag).types) == .text) else { return false }
            fileDrop.arm(geometry: geometry, panelRect: visible ? panelRect : nil)
        }
        cancelScheduledHide()
        return true
    }

    private func finishDrop(deliveredTo id: String?) {
        guard isRunning else { return }
        dragging = false
        noticeQueue.setPaused(false, reason: "drag")
        if borrowedCompact { notices.schedule() }
        if let id {
            cancelReveal()
            show(.expanded, anchored: true)
            pageLayout.setCurrentPage(pageLayout.pageIndex(forModuleID: id))
            session.revealRequest = .init(moduleID: id)
            pointerEnteredPanel = true
        }
        if desiredMode != .hidden { resumePointerTracking() }
    }

    private func resumePointerTracking() {
        let point = pointerLocation()
        updateWindowInteractivity(pointer: point)
        handlePointerMove(point, dragging: dragging)
    }

    private func enterNotch() {
        guard desiredMode != .expanded, settings.hoverMode != .off, !holdsPanel else { return }
        show(settings.hoverMode == .expand ? .expanded : .compact, anchored: true)
        pointerEnteredPanel = true
    }

    private func cancelHover() {
        hoverTask?.cancel()
        hoverTask = nil
    }

    /// 读取当前显示的模块。默认提示、停用项和中间的空白按普通展开处理。
    private func openCompactSlot(_ side: CompactSide?) {
        guard desiredMode == .compact else { return }
        if let id = notices.visible?.item.id { openNotice(id); return }
        if let side, let slot = CompactContent.resolve(registry.enabledModules, settings: settings, side: side) {
            pageLayout.reveal(slot.moduleID)
            session.revealRequest = .init(moduleID: slot.moduleID)
            show(.expanded, anchored: true, preservePage: true)
        } else {
            show(.expanded, anchored: true)
        }
        pointerEnteredPanel = true
    }

    func handleLocalClick(_ event: NSEvent) {
        if event.type != .leftMouseUp, event.window !== panel.window { outsideInteraction() }
        guard desiredMode != .hidden,
              let window = panel.window,
              event.window === window,
              let geometry
        else { return }

        let pointInWindow = event.locationInWindow
        let screenPoint = window.convertPoint(toScreen: pointInWindow)

        if event.type == .rightMouseDown {
            presentContextMenu(at: pointInWindow, in: window)
            return
        }
        if event.type == .leftMouseUp {
            defer { swipeOrigin = nil }
            guard let origin = swipeOrigin, desiredMode == .expanded, !session.showsRecent, !session.isExporting else { return }
            if let delta = PageSwipe.turn(from: origin, to: pointInWindow) { pageLayout.turnPage(by: delta) }
            return
        }

        // 不用整块面板的 SwiftUI DragGesture 与 NSDraggingSource 争夺同一串鼠标事件。
        swipeOrigin = nil
        if desiredMode == .expanded, panelRect?.contains(screenPoint) == true,
           let content = window.contentView,
           !(content.hitTest(content.superview?.convert(pointInWindow, from: nil) ?? pointInWindow) is FileDragSourceView) {
            swipeOrigin = pointInWindow
        }

        switch desiredMode {
        case .compact:
            guard panelRect?.contains(screenPoint) == true else { return }
            let offset = screenPoint.x - geometry.screenFrame.midX - session.compactOffset
            let gap = (geometry.notchRect?.width ?? 4) / 2
            openCompactSlot(abs(offset) <= gap ? nil : (offset < 0 ? .leading : .trailing))
        case .expanded:
            // 展开后点刘海本身等于收起。
            if geometry.notchRect?.contains(screenPoint) == true { hide() }
        case .hidden:
            break
        }
    }

    /// 横向滚动每次手势翻一页，滚动量为负时显示下一页。
    /// 事件到达监视器时可能尚未绑定窗口，所以根据指针位置判断是否命中面板。
    func handleScroll(_ event: NSEvent) {
        guard desiredMode == .expanded, !session.showsRecent, !session.isExporting, !fileDrop.isActive,
              !isTrackingMenu, let panelRect else { return }
        guard panelRect.contains(pointerLocation()) else {
            // 面板已经缩到指针上方时，同一次横扫的尾帧不能解除停留保护。
            let wheel = event.phase.isEmpty && abs(event.scrollingDeltaY) > abs(event.scrollingDeltaX)
            if event.momentumPhase.isEmpty && (event.phase.contains(.began) || wheel) {
                outsideInteraction()
            }
            return
        }

        if let delta = swipe.turn(x: event.scrollingDeltaX, y: event.scrollingDeltaY, timestamp: event.timestamp,
                                  began: event.phase.contains(.began), momentum: !event.momentumPhase.isEmpty,
                                  precise: event.hasPreciseScrollingDeltas) {
            pageLayout.turnPage(by: delta)
        }
    }

    func outsideInteraction() {
        guard pointerReturn.isActive, !isTrackingMenu, !isPointerOverPanel(pointerLocation()) else { return }
        pointerReturn.cancel()
        scheduleHide(after: hideDelay)
    }

    private func presentContextMenu(at pointInWindow: NSPoint, in window: NSWindow) {
        guard let menu = contextMenuProvider?(), let contentView = window.contentView else { return }
        menu.popUp(positioning: nil, at: contentView.convert(pointInWindow, from: nil), in: contentView)
    }

    private var hideDelay: Duration {
        desiredMode == .compact ? .milliseconds(250) : .milliseconds(settings.hideDelay)
    }

    private func scheduleHide(after delay: Duration) {
        guard desiredMode != restMode, !holdsPanel, hideTask == nil else { return }
        hideTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self else { return }
            self.hideTask = nil
            if !self.holdsPanel, !self.shouldStayOpen(at: self.pointerLocation()) { self.show(self.restMode) }
        }
    }

    private func cancelScheduledHide() {
        hideTask?.cancel()
        hideTask = nil
    }

    private func shouldStayOpen(at point: NSPoint) -> Bool {
        guard let panelRect else { return true }
        if panelRect.contains(point) || geometry?.isTriggered(by: point) == true ||
            geometry?.inApproach(point, to: panelRect) == true {
            pointerReturn.cancel()
            return true
        }
        return pointerReturn.holding(at: point, in: panelRect)
    }

    private func reconcilePointer(at point: NSPoint) {
        if shouldStayOpen(at: point) {
            pointerEnteredPanel = true
            cancelScheduledHide()
        } else if pointerEnteredPanel {
            scheduleHide(after: hideDelay)
        }
    }

    private func reconcilePointerAfterSettle() {
        guard desiredMode != .hidden, panelRect != nil else { return }
        reconcilePointer(at: pointerLocation())
    }

    // MARK: - 几何与交互

    private func refreshDisplays() {
        screens = NSScreen.screens
        catalog = DisplayCatalog(displays: screens.map(DisplayInfo.init))
        currentScreen = nil
        selectScreen(catalog.resolve(settings.display, at: pointerLocation()))
    }

    private func selectScreen(_ index: Int?) {
        noticeQueue.setPaused(index == nil, reason: "display")
        guard index != currentScreen else { return }
        cancelHover()
        hoverSuppressed = false
        currentScreen = index
        if let limit = geometry?.contentLimit, limit != session.contentLimit { session.contentLimit = limit }
        if let geometry {
            if session.compactAvailable != geometry.compactAvailable { session.compactAvailable = geometry.compactAvailable }
            if session.compactSplit != geometry.hasNotch { session.compactSplit = geometry.hasNotch }
            if session.cardWidthLimit != geometry.cardWidthLimit { session.cardWidthLimit = geometry.cardWidthLimit }
        }
    }

    /// 换页、开关模块或动态内容变高时，下一轮布局后同步点击范围。
    private func contentDidResize() {
        Task { @MainActor [weak self] in
            guard let self, self.desiredMode != .hidden else { return }
            self.refreshPanelRect()
            let point = self.pointerLocation()
            self.updateWindowInteractivity(pointer: point)
            self.reconcilePointer(at: point)
        }
    }

    private func prepareForSleep() {
        screenRefreshTask?.cancel()
        cancelHover()
        fileDrop.cancel()
        session.isPinned = false
        show(.hidden, retiring: true)
        registry.present([])
    }

    private func handleScreenChange() {
        guard isRunning else { return }
        // 改变拓扑会使库在主屏自行新建窗口。先使旧窗口失效，再统一更新快照。
        screenRefreshTask?.cancel()
        let pinned = session.isPinned && desiredMode != .hidden
        let previewing = session.isPreviewing && desiredMode != .hidden
        cancelHover()
        fileDrop.cancel()
        show(.hidden, retiring: true)
        refreshDisplays()
        if pinned || previewing, targetScreen != nil {
            session.isPreviewing = previewing
            show(.expanded, preservePage: true)
        } else {
            session.isPinned = false
            if restMode == .compact { show(.compact, anchored: true) }
        }

        // 屏幕变化通知是异步到达库的。合并连续通知，并处理晚到的空窗口。
        screenRefreshTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled, let self else { return }
            panel.discardIfHidden()
        }
    }

    private func handleHoverModeChange() {
        fileDrop.cancel()
        cancelHover()
        guard !session.staysOpen else { return }
        show(restMode)
    }

    /// 根据窗口布局结果计算面板在屏幕上的矩形。两侧紧凑指示等宽，外框保持居中。
    private func refreshPanelRect() {
        guard
            let geometry,
            let window = panel.window,
            let contentView = window.contentView
        else { return }
        if window.level != IslandWindowLevel.panel { NotchPanelFocus.configure(window) }

        let size = contentView.fittingSize
        // 窗口库默认只占半屏。小尺寸显示器上按需拓宽透明窗口，保持内容和指针命中范围居中。
        if desiredMode == .expanded, size.width > window.frame.width + 0.5 {
            let width = min(geometry.screenFrame.width, ceil(size.width))
            if width > window.frame.width {
                var frame = window.frame
                frame.size.width = width
                frame.origin.x = geometry.screenFrame.midX - width / 2
                window.setFrame(frame, display: false)
            }
        }
        guard let rect = geometry.panelRect(fitting: size) else { return }
        if let old = panelRect, desiredMode == .expanded, pointerEnteredPanel,
           !session.isExporting, !fileDrop.isActive, !session.staysOpen {
            pointerReturn.resized(from: old, to: rect, at: pointerLocation())
        }
        panelRect = rect
        if desiredMode == .expanded {
            fileDrop.attach(to: panel.window, rect: panelRect)
        }
    }

    /// 面板范围内接收鼠标事件，范围外点击穿透到下方应用。
    private func updateWindowInteractivity(pointer: NSPoint) {
        guard let window = panel.window else { return }
        let isInteractive = desiredMode != .hidden && !session.isExporting && isPointerOverPanel(pointer)
        let shouldIgnoreMouseEvents = !isInteractive
        guard window.ignoresMouseEvents != shouldIgnoreMouseEvents else { return }
        window.ignoresMouseEvents = shouldIgnoreMouseEvents
        Log.debug("ignoresMouseEvents=\(shouldIgnoreMouseEvents)")
    }

    /// 指针是否在面板上。有刘海的屏幕上，硬件刘海本身始终属于面板，
    /// 所以面板刚出现、外框还没算出来时也能立刻操作。
    private func isPointerOverPanel(_ pointer: NSPoint) -> Bool {
        if let panelRect, panelRect.contains(pointer) { return true }
        guard let geometry, geometry.hasNotch else { return false }
        return geometry.isTriggered(by: pointer)
    }

    /// 库在 expand()/compact() 内部同步创建窗口，然后才进入动画等待。
    /// 这里在随后的几轮主循环里把窗口的交互范围同步好，避免动画期间吞掉面板之外的点击。
    private func syncInteractivityWhenWindowAppears(attempts: Int = 6) {
        guard desiredMode != .hidden else { return }
        guard let window = panel.window else {
            guard attempts > 0 else { return }
            Task { @MainActor [weak self] in
                self?.syncInteractivityWhenWindowAppears(attempts: attempts - 1)
            }
            return
        }
        NotchPanelFocus.configure(window)
        refreshPanelRect()
        updateWindowInteractivity(pointer: pointerLocation())
    }
}
