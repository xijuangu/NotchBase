import AppKit
#if canImport(NotchBaseSDK)
import NotchBaseSDK
#endif

/// 只为当前可见的通知排版。绘制和读屏共用事件标识，等待项无需创建视图。
@MainActor
struct NoticePresentation {
    struct Segment {
        let icon: NoticeIcon?
        let value: String?
        let progress: Double?
        let valueWidth: CGFloat
        let progressWidth: CGFloat
        let text: String
        let size: CGSize
        let textWidth: CGFloat
        let naturalTextWidth: CGFloat
        let offset: CGFloat
    }

    struct Frame {
        let left: Segment?
        let right: Segment?
    }

    static let font = NSFont.systemFont(ofSize: 12, weight: .medium)
    static let numberFont = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
    static let gap: CGFloat = 4
    static let iconWidth: CGFloat = 14

    private static func width(_ text: String) -> CGFloat {
        ceil((text as NSString).size(withAttributes: [.font: font]).width)
    }

    /// 百分比预留三位数。空间不足时进度条收为圆环，文字仍至少可以显示一个字素。
    @MainActor
    private struct Metrics {
        let text: String
        let natural: CGFloat
        let valueWidth: CGFloat
        let fixed: CGFloat
        let hasProgress: Bool

        init(_ segment: NoticeSegment) {
            text = segment.text ?? ""
            natural = NoticePresentation.width(text)
            hasProgress = segment.progress != nil
            if let value = segment.value {
                let sample = value.hasSuffix("%") ? "100%" : "000"
                let widths = [sample, value].map {
                    ($0 as NSString).size(withAttributes: [.font: NoticePresentation.numberFont]).width
                }
                valueWidth = ceil(widths.max() ?? 0)
            } else { valueWidth = 0 }
            let parts = [segment.icon != nil, natural > 0, valueWidth > 0, hasProgress].filter { $0 }.count
            fixed = (segment.icon == nil ? 0 : NoticePresentation.iconWidth) + valueWidth +
                CGFloat(max(0, parts - 1)) * NoticePresentation.gap
        }

        var minimum: CGFloat { fixed + min(16, natural) + (hasProgress ? 12 : 0) }
        var size: CGSize { CGSize(width: natural + fixed + (hasProgress ? 36 : 0), height: 18) }
    }

    /// 时间坐标以本条通知首次可读为零。换屏时沿用上次的偏移量，只补足剩余文字的播放时间。
    @MainActor
    private struct Reading {
        struct Page {
            let text: String
            let width: CGFloat
            let start: String.Index
        }
        let text: String
        let size: CGSize
        let natural: CGFloat
        let viewport: CGFloat
        let valueWidth: CGFloat
        let progressWidth: CGFloat
        let start: TimeInterval
        let origin: CGFloat
        let distance: CGFloat
        let tailUntil: TimeInterval
        let pages: [Page]

        init(_ measure: Metrics, size: CGSize, previous: Reading?, elapsed: TimeInterval,
             begins: TimeInterval, reduced: Bool) {
            text = measure.text
            self.size = size
            natural = measure.natural
            progressWidth = measure.hasProgress ? (size.width >= measure.size.width ? 36 : 12) : 0
            let free = max(0, size.width - (measure.fixed - measure.valueWidth) - progressWidth)
            valueWidth = min(measure.valueWidth, max(0, free - min(16, natural)))
            viewport = min(natural, free - valueWidth)
            distance = max(0, natural - viewport)
            if distance == 0, let previous, previous.distance > 0 {
                tailUntil = elapsed + (reduced ? 1.6 : 0.7)
            } else {
                tailUntil = previous?.tailUntil ?? 0
            }
            origin = min(distance, previous?.readPosition(at: elapsed) ?? 0)
            start = max(elapsed, begins + (reduced ? 0 : 0.5))
            if reduced && distance > 0 {
                let index = previous?.page(at: elapsed)?.start ?? Self.firstVisible(in: text, at: origin)
                pages = Self.paginate(text, from: index, width: viewport)
            } else {
                pages = []
            }
        }

        var finish: TimeInterval {
            if !pages.isEmpty { return start + Double(pages.count) * 1.6 }
            return distance > 0 ? start + (distance - origin) / 40 + 0.7 : tailUntil
        }

        private func page(at elapsed: TimeInterval) -> Page? {
            guard !pages.isEmpty else { return nil }
            return pages[min(pages.count - 1, Int(max(0, elapsed - start) / 1.6))]
        }

        private func readPosition(at elapsed: TimeInterval) -> CGFloat {
            if let page = page(at: elapsed) { return NoticePresentation.width(String(text[..<page.start])) }
            return min(distance, origin + max(0, elapsed - start) * 40)
        }

        private static func firstVisible(in text: String, at offset: CGFloat) -> String.Index {
            guard offset > 0 else { return text.startIndex }
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: NoticePresentation.font]))
            let index = CTLineGetStringIndexForPosition(line, CGPoint(x: offset, y: 0))
            guard index >= 0, index < text.utf16.count else { return text.startIndex }
            let cluster = (text as NSString).rangeOfComposedCharacterSequence(at: index)
            return String.Index(utf16Offset: cluster.location, in: text)
        }

        /// 按字素测量，优先在空格处分段。保留分隔符，切换动态效果后仍能从可见字素接读。
        private static func paginate(_ text: String, from first: String.Index, width: CGFloat) -> [Page] {
            var start = first
            var result: [Page] = []
            while start < text.endIndex {
                var end = start
                var boundary: String.Index?
                while end < text.endIndex {
                    let next = text.index(after: end)
                    if end > start && NoticePresentation.width(String(text[start..<next])) > width { break }
                    if text[end].isWhitespace { boundary = next }
                    end = next
                }
                if end < text.endIndex, let boundary { end = boundary }
                let chunk = String(text[start..<end])
                result.append(Page(text: chunk, width: NoticePresentation.width(chunk), start: start))
                start = end
            }
            return result
        }

        func segment(_ current: NoticeSegment?, at elapsed: TimeInterval) -> Segment {
            let page = page(at: elapsed)
            return Segment(icon: current?.icon, value: current?.value, progress: current?.progress,
                           valueWidth: valueWidth, progressWidth: progressWidth, text: page?.text ?? text, size: size,
                           textWidth: viewport, naturalTextWidth: page?.width ?? natural,
                           offset: page == nil ? readPosition(at: elapsed) : 0)
        }
    }

    var item: NoticeQueue.Item
    var label: String { sourceTitle + "，" + item.notice.accessibilityLabel }
    let sourceTitle: String
    let available: CGSize
    let split: Bool
    let title: Bool
    let reduced: Bool
    let layout: ModuleCompactLayout
    private let left: Reading?
    private let right: Reading?
    private let switchAt: TimeInterval?
    var duration: TimeInterval {
        max(item.minimumDuration, (switchAt ?? 0) + 1.6, left?.finish ?? 0, right?.finish ?? 0)
    }
    var animates: Bool { !reduced && ((left?.distance ?? 0) > 0 || (right?.distance ?? 0) > 0) }
    var pageChanges: [TimeInterval] {
        var moments = [left, right].compactMap { $0 }.flatMap { line in
            line.pages.indices.dropFirst().map { line.start + Double($0) * 1.6 }
        }
        if let switchAt { moments.append(switchAt) }
        return moments.sorted()
    }

    init(item: NoticeQueue.Item, sourceTitle: String, available: CGSize, split: Bool, title: Bool,
         reduced: Bool, provider: (any ModuleLayoutProviding)? = nil,
         continuing previous: Self? = nil, elapsed: TimeInterval = 0) {
        let prior = previous?.item.id == item.id &&
            previous?.item.notice.left?.text == item.notice.left?.text &&
            previous?.item.notice.right?.text == item.notice.right?.text ? previous : nil
        self.item = item
        self.sourceTitle = sourceTitle
        self.available = available
        self.split = split
        self.title = title
        self.reduced = reduced
        let a = item.notice.left.map(Metrics.init), b = item.notice.right.map(Metrics.init)
        layout = .resolve(provider: provider, surface: title ? .title : .notice, noticeID: item.id,
                          available: available, split: split, left: a?.size, right: b?.size, spacing: 8,
                          leftMinimum: a?.minimum ?? 0, rightMinimum: b?.minimum ?? 0)
        if let a, let size = layout.left {
            left = Reading(a, size: size, previous: prior?.left, elapsed: elapsed, begins: 0, reduced: reduced)
        } else { left = nil }
        if layout.sequential {
            if let old = prior?.switchAt, elapsed >= old { switchAt = old }
            else { switchAt = max(1.6, left?.finish ?? 0) }
        } else { switchAt = nil }
        if let b, let size = layout.right {
            right = Reading(b, size: size, previous: prior?.right, elapsed: elapsed, begins: switchAt ?? 0, reduced: reduced)
        } else { right = nil }
    }

    func hasSameColumns(as next: CompactNotice) -> Bool {
        func same(_ before: NoticeSegment?, _ after: NoticeSegment?) -> Bool {
            before?.text == after?.text && (before?.value == nil) == (after?.value == nil) &&
            (before?.progress == nil) == (after?.progress == nil)
        }
        return same(item.notice.left, next.left) && same(item.notice.right, next.right)
    }

    func frame(at elapsed: TimeInterval) -> Frame {
        let second = switchAt.map { elapsed >= $0 }
        return Frame(left: second == true ? nil : left?.segment(item.notice.left, at: elapsed),
                     right: second == false ? nil : right?.segment(item.notice.right, at: elapsed))
    }
}

/// 返回摘要借用可见位置，保留被打断的模块排版和阅读进度。共用一次到期唤醒。
@MainActor
final class NoticeDisplay: ObservableObject {
    let queue: NoticeQueue
    @Published private(set) var visible: NoticePresentation?
    @Published private(set) var readingStarted: Date?
    private var lastModule: NoticePresentation?
    private var announcedNotice: UUID?
    private var announcedSummary: UUID?
    private var wake: Task<Void, Never>?
    private var deadline: (id: UUID, time: TimeInterval)?
    private var pending = false
    var onChange: (() -> Void)?
    var open: (UUID) -> Void = { _ in }
    var toggleRecent: () -> Void = {}
    var openRecord: (UUID) -> Void = { _ in }
    var titleSize: CGSize = .zero {
        didSet { if titleSize != oldValue && queue.current != nil { schedule() } }
    }
    var bannerWidth: CGFloat = 0 {
        didSet { if bannerWidth != oldValue && queue.current?.kind == .result { schedule() } }
    }
    static let bannerHeight: CGFloat = 48
    static let bannerInsets: CGFloat = 64
    static func bannerContent(width: CGFloat) -> CGSize {
        CGSize(width: max(0, width - bannerInsets), height: 21)
    }

    init(queue: NoticeQueue) {
        self.queue = queue
        queue.onChange = { [weak self] in self?.schedule() }
    }

    /// 更新读屏标签时保持安静。每条消息或返回摘要只主动播报一次。
    func takeAnnouncement() -> String? {
        guard let visible, queue.remaining != nil, visible.item.id == queue.current?.id else { return nil }
        let item = visible.item
        if item.isSummary {
            guard announcedSummary != item.id else { return nil }
            announcedSummary = item.id
        } else {
            guard announcedNotice != item.id else { return nil }
            announcedNotice = item.id
        }
        return visible.label
    }

    func schedule() {
        guard !pending else { return }
        pending = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            pending = false
            onChange?()
        }
    }

    func update(module: (any NotchModule)?, title: Bool, compact: CGSize, split: Bool, ready: Bool,
                reduced: Bool? = nil) {
        let header = queue.current?.kind == .result ? Self.bannerContent(width: bannerWidth) : titleSize
        let available = title ? header : compact
        let divided = !title && split
        if lastModule?.item.id != (queue.interruptedID ?? queue.current?.id) { lastModule = nil }
        guard let item = queue.current, item.isSummary || module?.id == item.source, !queue.isPaused,
              available.width > 0, available.height > 0 else {
            if visible != nil { visible = nil }
            queue.awaitReadability()
            cancelWake()
            return
        }

        let reduced = reduced ?? NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let previous = item.isSummary ? visible : lastModule
        if previous?.item.id != item.id || previous?.available != available || previous?.title != title ||
            previous?.split != divided || previous?.reduced != reduced ||
            previous?.hasSameColumns(as: item.notice) != true {
            let provider = module as? any ModuleLayoutProviding
            let next = NoticePresentation(item: item, sourceTitle: module?.title ?? "离开期间", available: available,
                                          split: divided, title: title, reduced: reduced, provider: provider,
                                          continuing: previous, elapsed: queue.elapsed)
            let changed = previous?.layout != next.layout
            if !item.isSummary { lastModule = next }
            visible = next
            if changed { next.layout.deliver(to: provider) }
        } else if visible?.item != item, var next = previous {
            next.item = item
            if !item.isSummary { lastModule = next }
            visible = next
        }

        guard ready, let current = visible, queue.current?.id == current.item.id else {
            queue.awaitReadability()
            cancelWake()
            return
        }
        queue.readable(item.id, duration: current.duration)
        guard let remaining = queue.remaining else { return }
        let end = queue.elapsed + remaining
        guard deadline?.id != item.id || abs((deadline?.time ?? 0) - end) > 0.001 else { return }
        cancelWake()
        deadline = (item.id, end)
        readingStarted = Date().addingTimeInterval(-queue.elapsed)
        wake = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(remaining)) } catch { return }
            guard let self, !Task.isCancelled else { return }
            deadline = nil
            queue.tick()
            schedule()
        }
    }

    private func cancelWake() {
        if readingStarted != nil { readingStarted = nil }
        wake?.cancel()
        wake = nil
        deadline = nil
    }

    func stop() {
        queue.onChange = nil
        onChange = nil
        queue.clear()
        cancelWake()
        lastModule = nil
        visible = nil
    }
}
