import Foundation
import Combine
#if canImport(NotchBaseSDK)
import NotchBaseSDK
#endif

enum NoticePause: Hashable {
    case lock, sleep, screenSleep
    case menu, fullScreen, drag, drop, export, session, display, recent
}

@MainActor
final class NoticeQueue: ObservableObject {
    struct Item: Equatable {
        let id: UUID
        let source: String
        var notice: CompactNotice
        let kind: NoticeKind
        let isSummary: Bool
        var minimumDuration: TimeInterval { kind == .result ? 6 : 3 }

        init(id: UUID, source: String, notice: CompactNotice, kind: NoticeKind? = nil, isSummary: Bool = false) {
            self.id = id
            self.source = source
            self.notice = notice
            self.kind = kind ?? notice.inferredKind
            self.isSummary = isSummary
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
    private var pauseReasons = Set<NoticePause>()
    private var played: TimeInterval = 0
    private var order: ArraySlice<UUID> = []
    private var items: [UUID: Item] = [:]
    var current: Item? { order.first.flatMap { items[$0] } }
    var interruptedID: UUID? { suspended.flatMap { items[$0.id]?.id } }
    var onChange: (() -> Void)?
    var onResultBurst: (() -> Void)?
    private var resultAnnounced = false
    // 这几个事件有各自的恢复信号。切换用户、全屏和菜单只暂停播放。
    private var away: Bool { !pauseReasons.isDisjoint(with: [.lock, .sleep, .screenSleep]) }
    private var awayIDs = Set<UUID>()
    private var suspended: (id: UUID, played: TimeInterval, duration: TimeInterval)?

    init(now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.now = now
    }

    var isPaused: Bool { !pauseReasons.isEmpty }
    var elapsed: TimeInterval { played + (started.map { max(0, now() - $0) } ?? 0) }
    var remaining: TimeInterval? { started == nil ? nil : max(0, duration - elapsed) }

    func setPaused(_ paused: Bool, reason: NoticePause) {
        guard pauseReasons.contains(reason) != paused else { return }
        let wasPaused = isPaused
        let wasAway = away
        if paused { pauseReasons.insert(reason) } else { pauseReasons.remove(reason) }
        if !wasAway && away, let item = current, item.isSummary, duration > 0 {
            // 下一次离开只汇总新的结果。尚未展示的摘要可等到恢复时一起播。
            finish(item.id)
            return
        }
        if wasAway && !away && !awayIDs.isEmpty {
            refreshSummary(returned: true)
        }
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
        let ticket = Ticket(id, queue: self)
        if away {
            // 进度已经过时。仍返回一次性句柄，调用方无需改走其他提醒渠道。
            guard item.kind == .result else { return ticket }
            awayIDs.insert(id)
        } else {
            order.append(id)
        }
        items[id] = item
        if item.kind == .result {
            recent = [Record(item: item, date: Date())] + recent.prefix(49)
            if !awayIDs.isEmpty { refreshSummary() }
        }
        if order.first == id { onChange?() }
        return ticket
    }

    /// 离开期间的结果只在最近通知中保留。摘要占用一次展示，结束后还原先前的阅读位置。
    private func refreshSummary(returned: Bool = false) {
        guard !awayIDs.isEmpty || current?.isSummary == true else { return }
        let kept = Set(recent.lazy.filter(\.unread).map(\.id))
        for id in awayIDs.subtracting(kept) {
            awayIDs.remove(id)
            items[id] = nil
        }
        guard !awayIDs.isEmpty else {
            if let item = current, item.isSummary { finish(item.id) }
            return
        }
        let notice = CompactNotice(left: .init(text: "\(awayIDs.count) 条新提醒"))
        if let item = current, item.isSummary {
            items[item.id]?.notice = notice
            onChange?()
        } else if returned {
            if let item = current { suspended = (item.id, elapsed, duration) }
            let id = UUID()
            items[id] = Item(id: id, source: "", notice: notice, isSummary: true)
            order.insert(id, at: order.startIndex)
            advance()
        }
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
        guard let item = current, item.id == id, !isPaused, duration?.isFinite != false else { return }
        let requested = max(item.minimumDuration, duration ?? self.duration)
        guard needsSurface || requested != self.duration else { return }
        needsSurface = false
        if started == nil { started = now() }
        let shouldSound = item.kind == .result && (item.isSummary ? self.duration == 0 : !resultAnnounced)
        self.duration = requested
        if shouldSound {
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
        refreshSummary()
    }

    func markAllRead() {
        var next = recent
        for i in next.indices { next[i].unread = false }
        recent = next
        refreshSummary()
    }

    func clearRecent() {
        recent.removeAll()
        refreshSummary()
    }

    func openRecord(_ id: UUID) {
        guard recent.contains(where: { $0.id == id }) else { return }
        markRead(id)
        finish(id)
    }

    private func cancel(_ id: UUID) -> Bool {
        guard finish(id) else { return false }
        if let index = recent.firstIndex(where: { $0.id == id }) { recent.remove(at: index) }
        refreshSummary()
        return true
    }

    @discardableResult
    private func finish(_ id: UUID) -> Bool {
        guard let item = items.removeValue(forKey: id) else { return false }
        if awayIDs.remove(id) != nil { return true }
        if order.first == id {
            order.removeFirst()
            if item.isSummary {
                for key in awayIDs { items[key] = nil }
                awayIDs.removeAll()
            }
            advance()
        } else {
            order.removeAll { $0 == id }
        }
        return true
    }

    func remove(source: String) {
        recent.removeAll { $0.item.source == source }
        refreshSummary()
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
        awayIDs.removeAll()
        suspended = nil
        items.removeAll()
        guard !order.isEmpty else { return }
        order = []
        advance()
    }

    private func advance() {
        if order.isEmpty {
            resultAnnounced = false
            order = []
            if awayIDs.isEmpty { items.removeAll() }
        } else if order.startIndex > 256 && order.startIndex > order.count {
            order = ArraySlice(Array(order))
        }
        started = nil
        duration = 0
        needsSurface = true
        played = 0
        if current?.isSummary != true, let saved = suspended {
            suspended = nil
            if current?.id == saved.id {
                played = saved.played
                duration = saved.duration
            }
        }
        onChange?()
    }
}
