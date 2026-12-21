import AppKit
import SwiftUI

/// 展开时直接使用岛的窗口。隐藏和紧凑时只在拖动靠近刘海时预备一个非激活窗口。
/// 两种窗口共用一个原生接收者。只有 AppKit 确认拖动进入后，才显示对应模块的投放提示。
@MainActor
final class FileDropController: NSObject, NSWindowDelegate, NSDraggingDestination {
    private let session: PanelSession
    private let resolve: () -> (any FileDropReceiving)?
    private let resolveText: () -> (any TextDropReceiving)?
    private let onEnd: (String?) -> Void
    private var receiver: (any NotchModule)?
    private var kind: DropKind?
    private weak var panel: NSWindow?
    private var panelTypes: [NSPasteboard.PasteboardType] = []
    private var panelRect: CGRect?
    private(set) var transient: NSPanel?
    private var watchdog: Task<Void, Never>?
    private var sequence: Int?
    private var prepared = false
    /// 记录已交付或目标已改变的拖动序号，防止重复交付。
    private var blockedSequence: Int?

    var targetID: String? { receiver?.id }
    var isActive: Bool { transient != nil || receiver != nil }

    init(session: PanelSession, resolve: @escaping () -> (any FileDropReceiving)?,
         resolveText: @escaping () -> (any TextDropReceiving)? = { nil },
         onEnd: @escaping (String?) -> Void) {
        self.session = session
        self.resolve = resolve
        self.resolveText = resolveText
        self.onEnd = onEnd
    }

    private var registeredTypes: [NSPasteboard.PasteboardType] {
        var types: [NSPasteboard.PasteboardType] = []
        if resolve() != nil { types.append(.fileURL) }
        if resolveText() != nil { types.append(.string) }
        return types
    }

    private func target(for kind: DropKind) -> (any NotchModule)? {
        switch kind {
        case .files: resolve()
        case .text: resolveText()
        }
    }

    func refreshTargets() {
        if let kind, target(for: kind) !== receiver { invalidate() }
        let types = registeredTypes
        if transient != nil && types.isEmpty { cancel() }
        guard let panel, types != panelTypes else { return }
        panelTypes = types
        panel.unregisterDraggedTypes()
        if !types.isEmpty { panel.registerForDraggedTypes(types) }
    }

    static func dropRect(geometry: ScreenGeometry, panelRect: CGRect?) -> CGRect {
        let screen = geometry.screenFrame
        let height = max(148, screen.maxY - (panelRect?.minY ?? screen.maxY))
        return CGRect(x: screen.midX - 205, y: screen.maxY - height, width: 410, height: height)
    }

    /// 库窗口的透明范围比岛大。仅在岛自身的屏幕矩形内接受文件。
    func attach(to window: NSWindow?, rect: CGRect?) {
        panelRect = rect
        guard panel !== window else { return }
        if let panel, panel.delegate === self {
            panel.unregisterDraggedTypes()
            panel.delegate = nil
        }
        panel = window
        panelTypes = []
        guard let window else { return }
        window.delegate = self
        refreshTargets()
    }

    /// 预留候选窗口的命中区域。实际内容在投放时从 NSDraggingInfo 获取。
    func arm(geometry: ScreenGeometry, panelRect: CGRect?) {
        guard !isActive, !session.isExporting, !registeredTypes.isEmpty else { return }
        let rect = Self.dropRect(geometry: geometry, panelRect: panelRect)
        let window = NSPanel(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel],
                             backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.isOpaque = false
        // 保留非零的背景覆盖，让 WindowServer 在投放提示出现前就能命中这个窗口。
        window.backgroundColor = NSColor.black.withAlphaComponent(0.01)
        window.hasShadow = false
        window.hidesOnDeactivate = false
        window.level = IslandWindowLevel.dropTarget
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]
        let prompt = PanelFileDrop(session: session, topInset: geometry.notchRect?.height ?? geometry.menubarHeight)
        let host = NSHostingView(rootView: prompt)
        host.sizingOptions = []
        host.frame = NSRect(origin: .zero, size: rect.size)
        window.contentView = host
        window.delegate = self
        window.registerForDraggedTypes(registeredTypes)
        transient = window
        window.orderFrontRegardless()
        Log.debug("file drop armed level=\(window.level.rawValue)")
        watchForAbandonedDrag()
    }

    private func watchForAbandonedDrag() {
        guard watchdog == nil else { return }
        // 若系统漏发结束通知，松开按键后仍给 AppKit 留出交付时间。
        watchdog = Task { [weak self] in
            var idleTicks = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(120))
                guard !Task.isCancelled, let self, self.isActive else { return }
                let released = NSEvent.pressedMouseButtons & 1 == 0
                let outside = self.transient.map {
                    !$0.frame.insetBy(dx: -32, dy: -40).contains(NSEvent.mouseLocation)
                } ?? false
                if self.sequence == nil && outside && !released {
                    self.cancel()
                    return
                }
                idleTicks = released ? idleTicks + 1 : 0
                if idleTicks >= (self.prepared ? 40 : self.sequence == nil ? 3 : 8) {
                    self.cancel()
                    return
                }
            }
        }
    }

    private func contains(_ sender: NSDraggingInfo) -> Bool {
        guard let window = sender.draggingDestinationWindow else { return false }
        let point = window.convertPoint(toScreen: sender.draggingLocation)
        if let transient { return window === transient && transient.frame.contains(point) }
        return window === panel && panelRect?.contains(point) == true
    }

    private func operation(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard !session.isExporting, contains(sender),
              sender.draggingSequenceNumber != blockedSequence,
              sender.draggingSourceOperationMask.contains(.copy),
              let candidate = DropKind(types: sender.draggingPasteboard.types),
              let target = target(for: candidate),
              receiver == nil || (receiver === target && kind == candidate)
        else { return [] }
        return .copy
    }

    func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        let operation = draggingUpdated(sender)
        Log.debug("file drop candidate copy=\(sender.draggingSourceOperationMask.contains(.copy)) file=\(sender.draggingPasteboard.types?.contains(.fileURL) == true) inside=\(contains(sender))")
        return operation
    }

    func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard operation(sender) == .copy, let candidate = DropKind(types: sender.draggingPasteboard.types),
              let target = target(for: candidate) else {
            if sequence == sender.draggingSequenceNumber {
                if let kind, target(for: kind) !== receiver || DropKind(types: sender.draggingPasteboard.types) != kind {
                    invalidate()
                } else { finish(nil) }
            }
            return []
        }
        if sequence != sender.draggingSequenceNumber {
            sequence = sender.draggingSequenceNumber
            receiver = target
            kind = candidate
            prepared = false
            session.dropPrompt = .init(title: target.title, symbol: target.icon)
            watchForAbandonedDrag()
            Log.debug("file drop entered")
        }
        return .copy
    }

    func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard sequence == sender.draggingSequenceNumber, operation(sender) == .copy else { return false }
        prepared = true
        return true
    }

    func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard sequence == sender.draggingSequenceNumber, let receiver else { return false }
        // 系统确认投放后指针可能已经移开。只复核接收者和会话，避免再按位置误判取消。
        guard prepared, !session.isExporting, let kind, target(for: kind) === receiver,
              sender.draggingSourceOperationMask.contains(.copy) else { invalidate(); return false }
        blockedSequence = sender.draggingSequenceNumber
        prepared = false
        let success = kind.deliver(from: sender.draggingPasteboard, to: receiver)
        Log.debug("drop accepted=\(success)")
        finish(success ? receiver.id : nil)
        return success
    }

    func draggingExited(_ sender: NSDraggingInfo?) {
        guard sender == nil || sender?.draggingSequenceNumber == sequence else { return }
        cancel()
    }

    func draggingEnded(_ sender: NSDraggingInfo) {
        guard sender.draggingSequenceNumber == sequence else { return }
        cancel()
    }

    private func invalidate() {
        if let sequence { blockedSequence = sequence }
        finish(nil)
    }

    func cancel() { finish(nil) }

    private func finish(_ deliveredID: String?) {
        guard isActive else { return }
        sequence = nil
        prepared = false
        receiver = nil
        kind = nil
        watchdog?.cancel()
        watchdog = nil
        session.dropPrompt = nil
        if let window = transient {
            transient = nil
            window.ignoresMouseEvents = true
            // AppKit 尚在发送 performDragOperation。等本轮返回后再撤掉接收窗口。
            Task { @MainActor in
                window.unregisterDraggedTypes()
                window.delegate = nil
                try? await Task.sleep(for: .seconds(IslandMotion.current.feedbackDuration))
                window.orderOut(nil)
            }
        }
        onEnd(deliveredID)
    }
}
