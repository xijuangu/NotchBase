import SwiftUI
#if canImport(NotchBaseSDK)
import NotchBaseSDK
#endif

/// 只有铃铛、紧凑区的未读点和打开的列表需要观察记录变化。
struct NoticeBell: View {
    @ObservedObject var queue: NoticeQueue
    let action: () -> Void

    var body: some View {
        let count = queue.unreadCount
        IconButton(systemName: count > 0 ? "bell.fill" : "bell",
                   accessibilityLabel: count > 0 ? "最近通知，\(count) 条未读" : "最近通知",
                   active: count > 0, action: action)
            .overlay(alignment: .topTrailing) {
                if count > 0 { UnreadDot() }
            }
            .accessibilityIdentifier("recent-notices")
    }
}

struct UnreadDot: View {
    var body: some View {
        Circle().fill(.mint).frame(width: 6, height: 6)
            .background(Circle().fill(.black).padding(-1.5))
            .accessibilityHidden(true).allowsHitTesting(false)
    }
}

struct RecentNoticesView: View {
    @ObservedObject var queue: NoticeQueue
    let registry: ModuleRegistry
    let height: CGFloat
    let open: (UUID) -> Void

    var body: some View {
        if queue.recent.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "bell").font(.title2)
                Text("暂无通知").font(.callout)
            }
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, minHeight: 98)
        } else {
            VStack(spacing: 8) {
                HStack(spacing: 14) {
                    let count = queue.unreadCount
                    Text(count > 0 ? "\(count) 条未读" : "已全部读过").foregroundStyle(.secondary)
                    Spacer()
                    if count > 0 { Button("全部已读") { queue.markAllRead() } }
                    Button("清空") { queue.clearRecent() }.foregroundStyle(.secondary)
                }
                .buttonStyle(.plain).font(.system(size: 12, weight: .medium)).padding(.horizontal, 5)
                ScrollView {
                    LazyVStack(spacing: 5) {
                        ForEach(queue.recent) { record in
                            if let source = registry.enabledModules.first(where: { $0.id == record.item.source }) {
                                row(record, title: source.title)
                            }
                        }
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(height: min(max(0, height - 29), CGFloat(min(queue.recent.count, 5)) * 67 - 5))
            }
        }
    }

    private func row(_ record: NoticeQueue.Record, title: String) -> some View {
        let date = record.date
        let label = record.item.notice.accessibilityLabel
        return HStack(spacing: 8) {
            Button { open(record.id) } label: {
                HStack(spacing: 9) {
                    UnreadDot().opacity(record.unread ? 1 : 0)
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text(verbatim: title).foregroundStyle(record.unread ? Color.mint : Color.secondary)
                                .fontWeight(.medium).lineLimit(1)
                            Spacer(minLength: 5)
                            Text(date.formatted(date: Calendar.current.isDateInToday(date) ? .omitted : .numeric,
                                                time: .shortened))
                                .foregroundStyle(.secondary).monospacedDigit()
                        }
                        .font(.system(size: 11))
                        Text(verbatim: label).font(.system(size: 13, weight: record.unread ? .semibold : .regular))
                            .foregroundStyle(.white.opacity(record.unread ? 1 : 0.76)).lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 58)
                .contentShape(Rectangle())
            }
            .buttonStyle(IslandPressStyle()).help(label)
            .accessibilityHint("打开来源卡片")
            .accessibilityValue(record.unread ? "未读" : "已读")
            if record.unread {
                IconButton(systemName: "checkmark", accessibilityLabel: "标为已读") {
                    queue.markRead(record.id)
                }
            } else {
                Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.secondary)
                    .frame(width: 24).accessibilityHidden(true).allowsHitTesting(false)
            }
        }
        .padding(.horizontal, 11).frame(height: 62)
        .background(record.unread ? Color.mint.opacity(0.095) : .white.opacity(0.075),
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}
