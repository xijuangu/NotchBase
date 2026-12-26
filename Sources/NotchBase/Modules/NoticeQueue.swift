import Foundation
import Combine
#if canImport(NotchBaseSDK)
import NotchBaseSDK
#endif

@MainActor
final class NoticeQueue: ObservableObject {
    struct Item: Equatable {
        let id: UUID
        let source: String
        var notice: CompactNotice
        let kind: NoticeKind

        init(id: UUID, source: String, notice: CompactNotice, kind: NoticeKind? = nil) {
            self.id = id
            self.source = source
            self.notice = notice
            self.kind = kind ?? notice.inferredKind
        }
    }

    struct Record: Identifiable {
        var item: Item
        let date: Date
        var unread = true
        var id: UUID { item.id }
    }

    @Published private(set) var recent: [Record] = []
    var unreadCount: Int { recent.lazy.filter(\.unread).count }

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
    var onResultBurst: (() -> Void)?
    private var resultAnnounced = false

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
    func post(_ notice: CompactNotice, source: String, kind: NoticeKind? = nil) -> (any CompactNoticeTicket)? {
        guard notice.isValid else { return nil }
        let id = UUID()
        let item = Item(id: id, source: source, notice: notice, kind: kind)
        items[id] = item
        order.append(id)
        if item.kind == .result {
            recent = [Record(item: item, date: Date())] + recent.prefix(49)
        }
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
        if current?.kind == .result && !resultAnnounced {
            resultAnnounced = true
            onResultBurst?()
        }
        onChange?()
    }

    private func update(_ id: UUID, side: NoticeSide, value: String?, progress: Double?) -> Bool {
        guard var item = items[id],
              let next = item.notice.updating(side: side, value: value, progress: progress) else { return false }
        if next != item.notice {
            item.notice = next
            items[id] = item
            if item.kind == .result, let index = recent.firstIndex(where: { $0.id == id }) {
                recent[index].item = item
            }
            if order.first == id { onChange?() }
        }
        return true
    }

    func tick() {
        if remaining == 0, let id = current?.id { finish(id) }
    }

    @discardableResult
    func consume(_ id: UUID) -> Bool {
        guard current?.id == id, finish(id) else { return false }
        markRead(id)
        return true
    }

    func markRead(_ id: UUID) {
        guard let index = recent.firstIndex(where: { $0.id == id }), recent[index].unread else { return }
        recent[index].unread = false
    }

    func markAllRead() {
        var next = recent
        for i in next.indices { next[i].unread = false }
        recent = next
    }

    func clearRecent() { recent.removeAll() }

    func openRecord(_ id: UUID) {
        guard recent.contains(where: { $0.id == id }) else { return }
        markRead(id)
        finish(id)
    }

    private func cancel(_ id: UUID) -> Bool {
        guard finish(id) else { return false }
        if let index = recent.firstIndex(where: { $0.id == id }) { recent.remove(at: index) }
        return true
    }

    @discardableResult
    private func finish(_ id: UUID) -> Bool {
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
        recent.removeAll { $0.item.source == source }
        let first = order.first
        order.removeAll { id in
            guard items[id]?.source == source else { return false }
            items[id] = nil
            return true
        }
        if first != order.first { advance() }
    }

    func clear() {
        recent.removeAll()
        guard !order.isEmpty else { return }
        order = []
        advance()
    }

    private func advance() {
        if order.isEmpty {
            resultAnnounced = false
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
