import AppKit
import Combine
import DynamicNotchKit
import SwiftUI

/// 刘海面板的状态机。
///
/// DynamicNotchKit 只负责“画一个刘海形状的窗口并播放展开/收起动画”；
/// 什么时候出现、什么时候收起、鼠标在多大范围内能操作面板，都由这里决定：
///
/// - 隐藏态不创建窗口，鼠标移到刘海上才创建，所以空闲时没有窗口，也没有定时器；
/// - 库的面板窗口覆盖屏幕上方四分之一，并且默认会吞掉这个范围内的所有点击。
///   因此指针离开面板外形时，这里把窗口设成“忽略鼠标事件”，让点击穿透到下面的应用；
/// - 展开和收起排进同一个串行队列，避免动画播放期间状态互相踩踏。
@MainActor
final class NotchCoordinator: ObservableObject {
    enum Mode: Equatable {
        case hidden
        case compact
        case expanded
    }

    /// 面板当前的实际状态。
    @Published private(set) var mode: Mode = .hidden

    /// 面板上的右键菜单（由组合根注入）。
    var contextMenuProvider: (() -> NSMenu?)?
    /// 面板上“设置”按钮的回调（由组合根注入）。
    var openSettingsHandler: (() -> Void)?

    private let settings: AppSettings
    private let registry: ModuleRegistry
    private let pageLayout: PageLayout

    private var geometry: ScreenGeometry?
    private var targetScreen: NSScreen?
    /// 想要达到的状态。切换请求一发出就更新，不等动画播完。
    private var desiredMode: Mode = .hidden
    /// 面板外形在屏幕坐标系里的矩形（留了余量）。窗口还没创建时为 nil。
    private var panelRect: NSRect?
    /// 面板出现后指针是否进入过面板。菜单展开的面板要等指针进过面板再移开才收起。
    private var pointerEnteredPanel = false
    /// 面板在指针还停在刘海上时被收起：指针离开刘海之前不再自动弹出。
    private var hoverSuppressed = false
    let session = PanelSession()
    private lazy var fileDrop = FileDropController(session: session, resolve: { [weak self] in
        guard let self else { return nil }
        return FileTransfer.receiver(in: self.registry, layout: self.pageLayout)
    }, onEnd: { [weak self] id in self?.finishFileDrop(deliveredTo: id) })
    private var holdsPanel: Bool { session.isPinned || session.isExporting || fileDrop.isActive }
    private var swipeOrigin: NSPoint?
    private var hoverTask: Task<Void, Never>?

    /// 翻页手势：累计的横向滚动量、这次手势是否已经翻过页、上一次滚动事件的时间。
    private var swipeDeltaX: CGFloat = 0
    private var hasTurnedPageInSwipe = false
    private var lastScrollTimestamp: TimeInterval = 0

    private var hideTask: Task<Void, Never>?
    private var operation: Task<Void, Never>?
    private var screenObserverTask: Task<Void, Never>?
    private var accessibilityObserver: AnyCancellable?
    private var subscriptions: Set<AnyCancellable> = []
    private var updateScheduled = false

    private lazy var notch: DynamicNotch<AnyView, AnyView, AnyView> = {
        let registry = self.registry
        let settings = self.settings
        let session = self.session
        let pageLayout = self.pageLayout
        return DynamicNotch(hoverBehavior: [], style: .auto) {
            AnyView(
                NotchPanelView(
                    registry: registry,
                    pageLayout: pageLayout,
                    session: session,
                    onOpenSettings: { [weak self] in self?.openSettingsHandler?() },
                    onCollapse: { [weak self] in self?.hide() },
                    onResize: { [weak self] in self?.contentDidResize() }
                )
            )
        } compactLeading: {
            AnyView(CompactSlotView(registry: registry, settings: settings, side: .leading))
        } compactTrailing: {
            AnyView(CompactSlotView(registry: registry, settings: settings, side: .trailing))
        }
    }()

    private lazy var pointerMonitor = PointerMonitor(
        onMove: { [weak self] point, dragging in self?.handlePointerMove(point, dragging: dragging) },
        onLocalClick: { [weak self] event in self?.handleLocalClick(event) },
        onScroll: { [weak self] event in self?.handleScroll(event) }
    )

    init(settings: AppSettings, registry: ModuleRegistry, pageLayout: PageLayout) {
        self.settings = settings
        self.registry = registry
        self.pageLayout = pageLayout
    }

    // MARK: - 对外接口

    func start() {
        refreshGeometry()
        configureNotch()
        pointerMonitor.start()

        screenObserverTask = Task { [weak self] in
            for await _ in NotificationCenter.default.notifications(named: NSApplication.didChangeScreenParametersNotification) {
                self?.handleScreenChange()
            }
        }

        settings.$hoverMode
            .dropFirst()
            .sink { [weak self] _ in self?.handleHoverModeChange() }
            .store(in: &subscriptions)

        session.$isExporting.dropFirst().sink { [weak self] exporting in
            guard let self else { return }
            self.swipeOrigin = nil
            if exporting {
                self.cancelScheduledHide()
                // 库的透明窗口覆盖半屏宽。导出期间必须把其下方的投放目标交还给系统。
                self.notch.windowController?.window?.ignoresMouseEvents = true
            } else {
                // @Published 在写入前发送，下一轮再取最终位置。
                Task { @MainActor [weak self] in self?.resumePointerTracking() }
            }
        }.store(in: &subscriptions)

        accessibilityObserver = NSWorkspace.shared.notificationCenter
            .publisher(for: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification)
            .sink { [weak self] _ in
                Task { @MainActor [weak self] in self?.configureNotch() }
            }

        // @Published 在写入前发通知。合并同一轮的布局和配置变化后读取最终值。
        for changes in [pageLayout.objectWillChange, registry.objectWillChange, settings.objectWillChange] {
            changes.sink { [weak self] _ in self?.scheduleModuleUpdate() }
                .store(in: &subscriptions)
        }
    }

    /// 展开面板。
    func expand() {
        show(.expanded)
    }

    /// 收起面板。
    func hide() {
        session.isPinned = false
        show(.hidden)
    }

    /// 展开或收起（菜单栏用）。
    func toggle() {
        desiredMode == .expanded ? hide() : expand()
    }

    func togglePreview() {
        if desiredMode == .expanded && session.isPinned { hide() }
        else { showPinned() }
    }

    /// 调试或设置预览。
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
            if let id = self.fileDrop.targetID, !self.registry.enabledIDs.contains(id) {
                self.fileDrop.cancel()
            }
            self.updateModules()
        }
    }

    private func updateModules() {
        switch desiredMode {
        case .hidden:
            registry.present([])
        case .compact:
            let slots = [CompactSide.leading, .trailing].compactMap { side in
                CompactContent.resolve(registry.enabledModules, settings: settings, side: side)?.moduleID
            }
            registry.present(Set(slots))
        case .expanded:
            registry.present(Set(pageLayout.visibleModules(in: registry).map(\.id)))
        }
    }

    // MARK: - 状态切换

    private func show(_ target: Mode) {
        let resolved = resolve(target)
        guard desiredMode != resolved, let screen = targetScreen else { return }

        cancelHover()
        // 库设置可见状态后还固定等待 400 ms。后续请求可打断这段等待，让形状从当前帧接续。
        // hide() 通过 continuation 回收窗口，必须让已经开始的回收完整返回。
        if desiredMode != .hidden { operation?.cancel() }
        if desiredMode == .hidden && resolved != .hidden { pageLayout.beginPresentation() }
        if resolved == .hidden {
            session.revealRequest = nil
            fileDrop.attach(to: nil, rect: nil)
            fileDrop.cancel()
        }
        desiredMode = resolved
        if resolved != .hidden { updateModules() }
        pointerEnteredPanel = false
        hoverSuppressed = resolved == .hidden && (geometry?.triggerRect.contains(NSEvent.mouseLocation) ?? false)
        cancelScheduledHide()

        if resolved == .hidden {
            // 收起动画期间就让点击穿透，不等动画结束。
            notch.windowController?.window?.ignoresMouseEvents = true
        }
        Log.debug("request \(resolved)")

        enqueue { [weak self] in
            // 略过排队期间已被取代的请求，避免快速进出时再闪一次过期的页面。
            guard let self, self.desiredMode == resolved else { return }
            switch resolved {
            case .expanded:
                self.syncInteractivityWhenWindowAppears()
                await self.notch.expand(on: screen)
            case .compact:
                self.syncInteractivityWhenWindowAppears()
                await self.notch.compact(on: screen)
            case .hidden:
                NotchPanelFocus.beginHide()
                defer { NotchPanelFocus.endHide() }
                if let window = self.notch.windowController?.window {
                    NotchPanelFocus.fadeResidue(window, motion: .current)
                }
                await self.notch.hide()
            }
            guard !Task.isCancelled else { return }
            self.mode = resolved
            if resolved == .hidden { self.panelRect = nil }
            self.refreshPanelRect()
            self.updateWindowInteractivity(pointer: NSEvent.mouseLocation)
            self.reconcilePointerAfterSettle()
            if self.desiredMode == .hidden && resolved == .hidden { self.updateModules() }
            Log.debug("settled \(resolved) panelRect=\(String(describing: self.panelRect)) window=\(self.notch.windowController?.window != nil)")
        }
    }

    /// 无刘海的屏幕上库不支持紧凑态，直接展开。
    private func resolve(_ target: Mode) -> Mode {
        guard target == .compact, geometry?.hasNotch == false else { return target }
        return .expanded
    }

    /// 窗口操作保持串行。已失效的可见状态可以提前结束，正在关闭的窗口完成清理后再重建。
    private func enqueue(_ work: @escaping @MainActor () async -> Void) {
        let previous = operation
        operation = Task { @MainActor in
            await previous?.value
            guard !Task.isCancelled else { return }
            await work()
        }
    }

    // MARK: - 指针

    private func handlePointerMove(_ point: NSPoint, dragging: Bool = false) {
        guard let geometry, !session.isExporting, !fileDrop.isActive else { return }
        if dragging {
            cancelHover()
            if prepareFileDrop(at: point, geometry: geometry) { return }
            // 拖动普通窗口或选中文本经过刘海时不弹出面板。
            if desiredMode == .hidden { return }
        }

        // 关闭途中如果指针重新进入，也要记录下一次唤起，不要求再移动一次。
        switch desiredMode {
        case .hidden:
            guard settings.hoverMode != .off else { return }
            guard geometry.triggerRect.contains(point) else {
                cancelHover()
                hoverSuppressed = false
                return
            }
            guard !hoverSuppressed else { return }
            guard hoverTask == nil else { return }
            if settings.hoverDelay == 0 {
                enterNotch()
            } else {
                hoverTask = Task { [weak self, delay = settings.hoverDelay] in
                    try? await Task.sleep(for: .milliseconds(delay))
                    guard !Task.isCancelled, let self else { return }
                    self.hoverTask = nil
                    guard self.geometry?.triggerRect.contains(NSEvent.mouseLocation) == true else { return }
                    self.enterNotch()
                }
            }

        case .compact, .expanded:
            // 外框还没算出来时先当作在面板内，避免刚出现就被收起。
            let isInside = panelRect?.contains(point) ?? true
            if isInside {
                pointerEnteredPanel = true
                cancelScheduledHide()
            } else if pointerEnteredPanel {
                Log.debug("pointer left panel at \(point)")
                scheduleHide(after: hideDelay)
            }
            updateWindowInteractivity(pointer: point)
        }
    }

    private func prepareFileDrop(at point: NSPoint, geometry: ScreenGeometry) -> Bool {
        let visible = desiredMode != .hidden
        guard visible || settings.hoverMode != .off else { return false }
        let rect = FileDropController.dropRect(geometry: geometry, panelRect: visible ? panelRect : nil)
        guard rect.insetBy(dx: -36, dy: -36).contains(point),
              FileTransfer.receiver(in: registry, layout: pageLayout) != nil else { return false }
        if desiredMode == .expanded, let window = notch.windowController?.window, let panelRect {
            fileDrop.attach(to: window, rect: panelRect)
            // 在进入面板之前打开命中，窗口的投放代理仍会检查岛的实际范围。
            window.ignoresMouseEvents = false
        } else {
            // 拖动专用粘贴板只作提前准备的提示。实际类型和地址始终来自 NSDraggingInfo。
            let nearNotch = geometry.triggerRect.insetBy(dx: -20, dy: -24).contains(point)
            guard nearNotch || (visible && panelRect?.contains(point) == true)
                || NSPasteboard(name: .drag).types?.contains(.fileURL) == true else { return false }
            fileDrop.arm(geometry: geometry, panelRect: visible ? panelRect : nil)
        }
        cancelScheduledHide()
        return true
    }

    private func finishFileDrop(deliveredTo id: String?) {
        if let id {
            expand()
            pageLayout.setCurrentPage(pageLayout.pageIndex(forModuleID: id))
            session.revealRequest = .init(moduleID: id)
            pointerEnteredPanel = true
        }
        if desiredMode != .hidden { resumePointerTracking() }
    }

    private func resumePointerTracking() {
        let point = NSEvent.mouseLocation
        updateWindowInteractivity(pointer: point)
        handlePointerMove(point)
        reconcilePointerAfterSettle()
    }

    private func enterNotch() {
        guard desiredMode == .hidden, settings.hoverMode != .off else { return }
        show(settings.hoverMode == .expand ? .expanded : .compact)
        pointerEnteredPanel = true
    }

    private func cancelHover() {
        hoverTask?.cancel()
        hoverTask = nil
    }

    private func handleLocalClick(_ event: NSEvent) {
        guard desiredMode != .hidden,
              let window = notch.windowController?.window,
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
            guard let origin = swipeOrigin, desiredMode == .expanded, !session.isExporting else { return }
            let dx = pointInWindow.x - origin.x
            if abs(dx) > 48, abs(dx) > abs(pointInWindow.y - origin.y) {
                pageLayout.turnPage(by: dx < 0 ? 1 : -1)
            }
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
            if panelRect?.contains(screenPoint) == true { expand() }
        case .expanded:
            // 展开后点刘海本身等于收起。
            if geometry.notchRect?.contains(screenPoint) == true { hide() }
        case .hidden:
            break
        }
    }

    /// 面板上的横向滚动（触控板双指滑动）翻页：一次手势只翻一页。
    ///
    /// 方向按滚动量符号判断：横向滚动量为负表示内容向左移动，露出右边的一页（下一页）。
    /// 这样“自然滚动”开和关都符合系统设置。
    ///
    /// 用指针位置判断事件是不是发生在面板上：滚动事件在监视器阶段可能还没绑定窗口，
    /// `event.window` 不可靠。
    private func handleScroll(_ event: NSEvent) {
        guard desiredMode == .expanded, !session.isExporting, !fileDrop.isActive,
              let panelRect, panelRect.contains(NSEvent.mouseLocation)
        else { return }

        // 一次手势只翻一页：手势开始时重置，手势结束后不重置，这样手指离开后的动量滚动不会再多翻一页。
        if event.phase.contains(.began) {
            swipeDeltaX = 0
            hasTurnedPageInSwipe = false
        }
        // 鼠标滚轮没有手势阶段，用事件间隔判断是不是同一次滚动。
        if event.timestamp - lastScrollTimestamp > 0.3 {
            swipeDeltaX = 0
            hasTurnedPageInSwipe = false
        }
        lastScrollTimestamp = event.timestamp

        guard !hasTurnedPageInSwipe,
              abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY)
        else { return }

        swipeDeltaX += event.scrollingDeltaX * (event.hasPreciseScrollingDeltas ? 1 : 10)
        guard abs(swipeDeltaX) > 40 else { return }

        hasTurnedPageInSwipe = true
        pageLayout.turnPage(by: swipeDeltaX < 0 ? 1 : -1)
        Log.debug("page turned by swipe")
    }

    private func presentContextMenu(at pointInWindow: NSPoint, in window: NSWindow) {
        guard let menu = contextMenuProvider?(), let contentView = window.contentView else { return }
        menu.popUp(positioning: nil, at: contentView.convert(pointInWindow, from: nil), in: contentView)
    }

    private var hideDelay: Duration {
        desiredMode == .compact ? .milliseconds(250) : .milliseconds(settings.hideDelay)
    }

    private func scheduleHide(after delay: Duration) {
        guard !holdsPanel, hideTask == nil else { return }
        hideTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self else { return }
            self.hideTask = nil
            if !self.holdsPanel { self.show(.hidden) }
        }
    }

    private func cancelScheduledHide() {
        hideTask?.cancel()
        hideTask = nil
    }

    /// 动画结束后按当前指针位置校正一次：动画期间指针已经离开面板就安排收起。
    private func reconcilePointerAfterSettle() {
        guard desiredMode != .hidden, pointerEnteredPanel, let panelRect else { return }
        guard !panelRect.contains(NSEvent.mouseLocation) else { return }
        scheduleHide(after: hideDelay)
    }

    // MARK: - 几何与交互

    private func refreshGeometry() {
        let screen = TargetScreen.preferred()
        targetScreen = screen
        geometry = screen?.screenGeometry
        if let geometry {
            // 库的窗口高度是屏幕的一半。预留刘海、标题行和库的上下内边距。
            let reserved = geometry.hasNotch ? (geometry.notchRect?.height ?? 0) + 64 : 116
            session.contentLimit = max(100, min(420, floor(geometry.screenFrame.height / 2 - reserved)))
        }
    }

    /// 换页、开关模块或动态内容变高时，下一轮布局后同步点击范围。
    private func contentDidResize() {
        Task { @MainActor [weak self] in
            guard let self, self.desiredMode == .expanded else { return }
            self.refreshPanelRect()
            self.updateWindowInteractivity(pointer: NSEvent.mouseLocation)
            self.handlePointerMove(NSEvent.mouseLocation)
        }
    }

    private func handleScreenChange() {
        fileDrop.cancel()
        cancelHover()
        refreshGeometry()
        guard desiredMode != .hidden else {
            // 库在屏幕参数变化时会无条件重建并显示窗口，即使处于隐藏态。隐藏态不该有窗口，直接关掉。
            discardLibraryWindow()
            return
        }
        // 屏幕参数变了，旧窗口的位置不再可信；先收起，下次唤起时按新几何重新创建。
        hide()
    }

    private func discardLibraryWindow() {
        guard let controller = notch.windowController else { return }
        controller.close()
        notch.windowController = nil
        panelRect = nil
        Log.debug("discarded stray window after screen change")
    }

    private func handleHoverModeChange() {
        fileDrop.cancel()
        cancelHover()
        guard !session.isPinned else { return }
        show(.hidden)
    }

    private func configureNotch() {
        let motion = IslandMotion.current
        notch.transitionConfiguration.skipIntermediateHides = true
        notch.transitionConfiguration.openingAnimation = motion.opening
        notch.transitionConfiguration.closingAnimation = motion.closing
        notch.transitionConfiguration.conversionAnimation = motion.conversion
    }

    /// 面板外形在屏幕坐标系里的矩形。尺寸直接从库的布局结果里取，不依赖库的内部边距常量。
    /// 紧凑态两侧槽位等宽，库不会横向平移外框。
    private func refreshPanelRect() {
        guard
            let geometry,
            let contentView = notch.windowController?.window?.contentView
        else { return }

        let size = contentView.fittingSize
        guard size.width > 0, size.height > 0 else { return }

        let margin: CGFloat = 6
        panelRect = NSRect(
            x: geometry.screenFrame.midX - size.width / 2 - margin,
            y: geometry.screenFrame.maxY - geometry.panelTopInset - size.height - margin,
            width: size.width + margin * 2,
            height: size.height + margin
        )
        if desiredMode == .expanded {
            fileDrop.attach(to: notch.windowController?.window, rect: panelRect)
        }
    }

    /// 只有指针在面板外形之内时窗口才接收鼠标事件；其余时候点击穿透到下面的应用。
    private func updateWindowInteractivity(pointer: NSPoint) {
        guard let window = notch.windowController?.window else { return }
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
        return geometry.triggerRect.contains(pointer)
    }

    /// 库在 expand()/compact() 内部同步创建窗口，然后才进入动画等待。
    /// 这里在随后的几轮主循环里把窗口的交互范围同步好，避免动画期间吞掉面板之外的点击。
    private func syncInteractivityWhenWindowAppears(attempts: Int = 6) {
        guard let window = notch.windowController?.window else {
            guard attempts > 0 else { return }
            Task { @MainActor [weak self] in
                self?.syncInteractivityWhenWindowAppears(attempts: attempts - 1)
            }
            return
        }
        NotchPanelFocus.configure(window)
        refreshPanelRect()
        updateWindowInteractivity(pointer: NSEvent.mouseLocation)
    }
}
