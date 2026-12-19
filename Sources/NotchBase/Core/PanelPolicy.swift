import Foundation

/// 只操作屏幕快照。数组顺序与 NSScreen.screens 一致，首项为系统主屏。
struct DisplayCatalog {
    let displays: [DisplayInfo]

    func resolve(_ preference: DisplayPreference, at point: CGPoint) -> Int? {
        switch preference {
        case .automatic: break
        case .followPointer:
            if let index = displays.firstIndex(where: { $0.geometry.containsPointer(point) }) {
                return index
            }
        case .fixed(let id):
            if let index = displays.firstIndex(where: { $0.id == id }) { return index }
        }
        // 断开固定屏时只做临时回退，重新接入仍可按原 UUID 选中。
        return displays.firstIndex { $0.geometry.hasNotch } ?? displays.indices.first
    }

    /// 双屏之间移动鼠标不会拖走已打开的面板。触及另一屏的唤起区才进行切换。
    func nextTarget(at point: CGPoint, current: Int?, visible: Bool,
                    pinned: Bool, dragging: Bool) -> Int? {
        guard let current, displays.indices.contains(current) else { return resolve(.followPointer, at: point) }
        if visible && pinned { return current }
        if displays[current].geometry.containsPointer(point) { return current }
        guard let next = resolve(.followPointer, at: point) else { return nil }
        let geometry = displays[next].geometry
        let triggered = dragging ? geometry.triggerRect.insetBy(dx: -36, dy: -36).contains(point)
                                 : geometry.isTriggered(by: point)
        return !visible || triggered ? next : current
    }
}

enum PanelMode: Equatable {
    case hidden, compact, expanded

    /// 没有显示器时仍然允许清理旧窗口。悬浮面板不支持紧凑态。
    func resolved(on geometry: ScreenGeometry?) -> PanelMode? {
        if self == .hidden { return .hidden }
        guard let geometry else { return nil }
        return self == .compact && !geometry.hasNotch ? .expanded : self
    }

    /// 如果要换屏或重建，必须先收完旧窗。否则库会跳过相同形态的请求，继续使用旧屏。
    func shouldRun(desired: PanelMode, changedDisplay: Bool) -> Bool {
        self == desired || (self == .hidden && changedDisplay)
    }
}

/// 所有外观请求都经过同一队列。新的展示可以替代旧展示，已开始的关闭必须收尾。
/// 不依赖窗口库，合成屏幕和可控的异步操作也能复现快速开合的竞态。
@MainActor
final class PanelTransitionQueue<Screen: AnyObject> {
    private var operation: Task<Void, Never>?
    private weak var requestedScreen: Screen?
    private(set) var desiredMode = PanelMode.hidden

    private(set) var isStopped = false

    func stop() {
        isStopped = true
        // 已开始的关闭必须完整返回，尤其是窗口库内部的 continuation。
        if desiredMode != .hidden { operation?.cancel() }
        desiredMode = .hidden
        requestedScreen = nil
    }

    @discardableResult
    func submit(_ mode: PanelMode, on screen: Screen?, retiring: Bool,
                run: @escaping @MainActor () async -> Void,
                settled: @escaping @MainActor () -> Void) -> Task<Void, Never> {
        guard !isStopped else { return Task {} }
        let previous = operation
        if desiredMode != .hidden { previous?.cancel() }
        desiredMode = mode
        requestedScreen = screen
        let next = Task { @MainActor [weak self] in
            await previous?.value
            guard let self, !isStopped, !Task.isCancelled,
                  mode.shouldRun(desired: desiredMode, changedDisplay: retiring || screen !== requestedScreen)
            else { return }
            await run()
            if !isStopped && !Task.isCancelled && mode == desiredMode { settled() }
        }
        operation = next
        return next
    }
}

/// 横扫翻页。忽略动量事件，避免停顿后的惯性滚动或换屏时重复翻页。
struct PageSwipe {
    private var deltaX: CGFloat = 0
    private var turned = false
    private var last: TimeInterval?

    mutating func turn(x: CGFloat, y: CGFloat, timestamp: TimeInterval, began: Bool,
                       momentum: Bool, precise: Bool) -> Int? {
        guard !momentum else { return nil }
        if began || last.map({ timestamp - $0 > 0.3 }) == true {
            deltaX = 0
            turned = false
        }
        last = timestamp
        guard !turned, abs(x) > abs(y) else { return nil }
        deltaX += x * (precise ? 1 : 10)
        guard abs(deltaX) > 40 else { return nil }
        turned = true
        return deltaX < 0 ? 1 : -1
    }

    static func turn(from start: CGPoint, to end: CGPoint) -> Int? {
        let dx = end.x - start.x
        guard abs(dx) > 48, abs(dx) > abs(end.y - start.y) else { return nil }
        return dx < 0 ? 1 : -1
    }
}
