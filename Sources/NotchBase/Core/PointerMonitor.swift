import AppKit

/// 监听指针位置，以及本应用窗口上的点击和滚动。
///
/// - 全局监听：事件被派发给别的应用时触发（指针不在本应用的窗口上）。
/// - 本地监听：事件被派发给本应用的窗口时触发。
///
/// 全局监听移动、拖拽和滚动，协调器只在面板内处理翻页。点击仅监听本应用。
@MainActor
final class PointerMonitor {
    private let onMove: (NSPoint, Bool) -> Void
    private let onLocalClick: (NSEvent) -> Void
    private let onScroll: (NSEvent) -> Void

    private var globalMoveMonitor: Any?
    private var localMoveMonitor: Any?
    private var localClickMonitor: Any?
    private var localScrollMonitor: Any?
    private var globalScrollMonitor: Any?

    init(
        onMove: @escaping (NSPoint, Bool) -> Void,
        onLocalClick: @escaping (NSEvent) -> Void,
        onScroll: @escaping (NSEvent) -> Void
    ) {
        self.onMove = onMove
        self.onLocalClick = onLocalClick
        self.onScroll = onScroll
    }

    func stop() {
        let tokens = [globalMoveMonitor, localMoveMonitor, localClickMonitor, localScrollMonitor, globalScrollMonitor]
        for token in tokens.compactMap({ $0 }) { NSEvent.removeMonitor(token) }
        globalMoveMonitor = nil
        localMoveMonitor = nil
        localClickMonitor = nil
        localScrollMonitor = nil
        globalScrollMonitor = nil
    }

    func start() {
        guard globalMoveMonitor == nil else { return }

        let moveMask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .leftMouseUp]
        globalMoveMonitor = NSEvent.addGlobalMonitorForEvents(matching: moveMask) { [weak self] event in
            self?.onMove(NSEvent.mouseLocation, event.type == .leftMouseDragged)
        }
        localMoveMonitor = NSEvent.addLocalMonitorForEvents(matching: moveMask) { [weak self] event in
            self?.onMove(NSEvent.mouseLocation, event.type == .leftMouseDragged)
            return event
        }
        localClickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp, .rightMouseDown]) { [weak self] event in
            self?.onLocalClick(event)
            return event
        }
        // 滚动事件本地和全局都监听：面板窗口不抢焦点，滚动事件不一定派发给本应用。
        // 本地事件原样放行，模块里的滚动视图照常工作；翻页由协调器按指针位置自己判断。
        localScrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            self?.onScroll(event)
            return event
        }
        globalScrollMonitor = NSEvent.addGlobalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            self?.onScroll(event)
        }
    }
}
