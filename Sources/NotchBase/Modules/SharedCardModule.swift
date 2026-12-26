import SwiftUI
#if canImport(NotchBaseSDK)
import NotchBaseSDK
#endif

extension SharedCard.Kind {
    var icon: String {
        switch self {
        case .clock: "clock"
        case .copy: "doc.on.doc"
        case .link: "arrow.up.right"
        }
    }

    var label: String {
        switch self {
        case .clock: "时钟"
        case .copy: "复制"
        case .link: "网页"
        }
    }
}

extension SharedCard {
    var icon: String {
        if items.allSatisfy({ $0.kind == .clock }) { return "globe" }
        if items.allSatisfy({ $0.kind == .copy }) { return "text.quote" }
        if items.allSatisfy({ $0.kind == .link }) { return "link" }
        return "square.stack.3d.up"
    }
}

/// 用户点按已启用卡片的一行时，执行对应的内置操作。
@MainActor
final class SharedCardModule: ImportedModule {
    let card: SharedCard
    nonisolated var id: String { card.moduleID }
    var title: String { card.title }
    var icon: String { card.icon }
    var summary: String { "由 \(card.author) 分享" }
    private var active = false
    private let copy: (String) -> Bool
    private let openURL: (URL) -> Bool

    init(card: SharedCard, copy: @escaping (String) -> Bool = { text in
        let board = NSPasteboard.general
        board.clearContents()
        return board.setString(text, forType: .string)
    }, openURL: @escaping (URL) -> Bool = { NSWorkspace.shared.open($0) }) {
        self.card = card
        self.copy = copy
        self.openURL = openURL
    }

    func activationDidChange(isActive: Bool) { active = isActive }
    func makeExpandedView() -> AnyView { AnyView(SharedCardView(module: self).id(ObjectIdentifier(self))) }

    func perform(_ index: Int) -> Bool {
        guard active, card.items.indices.contains(index) else { return false }
        let item = card.items[index]
        switch item.kind {
        case .clock: return false
        case .copy: return copy(item.value)
        case .link: return SharedCard.validatedURL(item.value).map(openURL) ?? false
        }
    }

    static func clock(_ date: Date, zone: TimeZone, local: TimeZone = .current) -> (day: String, time: String) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        // 两地以各自此刻的 UTC 偏移换算日期，避免跨夏令时边界时借用另一个时刻的偏移。
        func dayNumber(in zone: TimeZone) -> Int {
            Int(floor((date.timeIntervalSince1970 + Double(zone.secondsFromGMT(for: date))) / 86_400))
        }
        let days = dayNumber(in: zone) - dayNumber(in: local)
        let day = days == 0 ? "今天" : days == 1 ? "明天" : days == -1 ? "昨天" : (days > 0 ? "后天" : "前天")
        return (day, String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0))
    }
}

private struct SharedCardView: View {
    let module: SharedCardModule
    @State private var feedback: Int?
    @State private var success = false
    @State private var request = 0

    var body: some View {
        Group {
            if module.card.items.contains(where: { $0.kind == .clock }) {
                TimelineView(.everyMinute) { context in rows(context.date) }
            } else {
                rows(.now)
            }
        }
        .task(id: request) {
            guard feedback != nil else { return }
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { feedback = nil }
        }
    }

    private func rows(_ date: Date) -> some View {
        VStack(spacing: 5) {
            ForEach(module.card.items.indices, id: \.self) { index in
                let item = module.card.items[index]
                if item.kind == .clock, let zone = TimeZone(identifier: item.value) {
                    let value = SharedCardModule.clock(date, zone: zone)
                    HStack(spacing: 12) {
                        Text(item.title).lineLimit(1)
                        Spacer(minLength: 4)
                        Text(value.day).font(.caption).foregroundStyle(.secondary)
                        Text(value.time).font(.system(size: 19, weight: .semibold, design: .rounded))
                            .monospacedDigit().foregroundStyle(.mint)
                    }
                    .frame(minHeight: 30).padding(.horizontal, 6)
                    .help(item.value).accessibilityElement(children: .combine)
                } else {
                    action(item, index: index)
                }
            }
        }
        .font(.system(size: 13, weight: .medium))
    }

    private func action(_ item: SharedCard.Item, index: Int) -> some View {
        let detail = item.kind == .link ? (SharedCard.validatedURL(item.value)?.host ?? "") : item.value
        let state = item.kind == .copy ? (success ? "已复制" : "复制失败") : (success ? "已打开" : "打开失败")
        return Button {
            success = module.perform(index)
            feedback = index
            request += 1
        } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title)
                    Text(verbatim: detail).font(.caption).foregroundStyle(.secondary).truncationMode(.middle)
                }.lineLimit(1)
                Spacer(minLength: 0)
                if feedback == index {
                    Text(state).font(.caption).foregroundStyle(success ? Color.mint : .orange)
                } else {
                    Image(systemName: item.kind.icon).foregroundStyle(.mint)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 9))
            .contentShape(Rectangle())
        }
        .buttonStyle(IslandPressStyle()).help(item.value)
        .accessibilityLabel(item.kind.label + " " + item.title).accessibilityValue(feedback == index ? state : detail)
    }
}
