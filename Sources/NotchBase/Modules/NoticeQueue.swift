import Foundation
#if canImport(NotchBaseSDK)
import NotchBaseSDK
#endif

@MainActor
final class NoticeQueue {
    struct Item: Equatable {
        let id: UUID
        let source: String
        let notice: CompactNotice
    }

    private final class Ticket: CompactNoticeTicket {
        let id: UUID
        weak var queue: NoticeQueue?

        init(_ id: UUID, queue: NoticeQueue) {
            self.id = id
            self.queue = queue
        }

        func cancel() -> Bool { queue?.cancel(id) ?? false }
        func update(side: NoticeSide, value: String?, progress: Double?) -> Bool {
            queue?.update(id, side: side, value: value, progress: progress) ?? false
        }
    }

    private let now: () -> TimeInterval
    private var started: TimeInterval?
    private var duration: TimeInterval = 0
    private var needsSurface = true
    private var pauseReasons = Set<String>()
    private var played: TimeInterval = 0
    private var order: ArraySlice<UUID> = []
    private var items: [UUID: Item] = [:]
    var current: Item? { order.first.flatMap { items[$0] } }
    var onChange: (() -> Void)?

    init(now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.now = now
    }

    var isPaused: Bool { !pauseReasons.isEmpty }
    var elapsed: TimeInterval { played + (started.map { max(0, now() - $0) } ?? 0) }
    var remaining: TimeInterval? { started == nil ? nil : max(0, duration - elapsed) }

    func setPaused(_ paused: Bool, reason: String) {
        let wasPaused = isPaused
        if paused { pauseReasons.insert(reason) } else { pauseReasons.remove(reason) }
        guard wasPaused != isPaused, current != nil else { return }
        played = elapsed
        started = isPaused || needsSurface ? nil : now()
        onChange?()
    }

    @discardableResult
    func post(_ notice: CompactNotice, source: String) -> (any CompactNoticeTicket)? {
        guard notice.isValid else { return nil }
        let id = UUID()
        items[id] = Item(id: id, source: source, notice: notice)
        order.append(id)
        if order.count == 1 { onChange?() }
        return Ticket(id, queue: self)
    }

    /// 跨窗口或中断后，保留阅读进度，等新位置实际可读再继续。
    func awaitReadability() {
        guard !needsSurface else { return }
        needsSurface = true
        if started != nil {
            played = elapsed
            started = nil
            onChange?()
        }
    }

    /// 时长按首次可读起算。换屏后采纳重新测得的结束时刻，普通续播沿用原计划。
    func readable(_ id: UUID, duration: TimeInterval? = nil) {
        guard current?.id == id, !isPaused, duration?.isFinite != false else { return }
        let requested = max(3, duration ?? self.duration)
        guard needsSurface || requested != self.duration else { return }
        needsSurface = false
        if started == nil { started = now() }
        self.duration = requested
        onChange?()
    }

    private func update(_ id: UUID, side: NoticeSide, value: String?, progress: Double?) -> Bool {
        guard let item = items[id],
              let next = item.notice.updating(side: side, value: value, progress: progress) else { return false }
        if next != item.notice {
            items[id] = Item(id: id, source: item.source, notice: next)
            if order.first == id { onChange?() }
        }
        return true
    }

    func tick() {
        if remaining == 0, let id = current?.id { consume(id) }
    }

    @discardableResult
    func consume(_ id: UUID) -> Bool {
        current?.id == id && cancel(id)
    }

    private func cancel(_ id: UUID) -> Bool {
        guard items.removeValue(forKey: id) != nil else { return false }
        if order.first == id {
            order.removeFirst()
            advance()
        } else {
            order.removeAll { $0 == id }
        }
        return true
    }

    func remove(source: String) {
        let first = order.first
        order.removeAll { id in
            guard items[id]?.source == source else { return false }
            items[id] = nil
            return true
        }
        if first != order.first { advance() }
    }

    func clear() {
        guard !order.isEmpty else { return }
        order = []
        advance()
    }

    private func advance() {
        if order.isEmpty {
            order = []
            items.removeAll()
        } else if order.startIndex > 256 && order.startIndex > order.count {
            order = ArraySlice(Array(order))
        }
        started = nil
        duration = 0
        needsSurface = true
        played = 0
        onChange?()
    }
}
