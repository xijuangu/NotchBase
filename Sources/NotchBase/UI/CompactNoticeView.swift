import SwiftUI
#if canImport(NotchBaseSDK)
import NotchBaseSDK
#endif

struct CompactNoticeView: View {
    @ObservedObject var display: NoticeDisplay
    let presentation: NoticePresentation
    var side: NoticeSide?
    var prominent = false
    @State private var highlighted = false

    var body: some View {
        let id = presentation.item.id
        Button { display.open(id) } label: {
            Group {
                if prominent { banner }
                else { content }
            }
                .font(Font(NoticePresentation.font))
                .foregroundStyle(.white)
                .lineLimit(1)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: presentation.label))
        .accessibilityHint(presentation.item.isSummary ? "查看最近通知" : "打开来源卡片")
        .accessibilityIdentifier("compact-notice")
        .accessibilityHidden(side == .left ? presentation.layout.left == nil :
                             side == .right && presentation.layout.left != nil)
    }

    private var banner: some View {
        let width = presentation.available.width + NoticeDisplay.bannerInsets
        let shape = RoundedRectangle(cornerRadius: 13, style: .continuous)
        return HStack(spacing: 8) {
            Image(systemName: "bell.fill")
                .foregroundStyle(.mint).frame(width: 16)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: presentation.sourceTitle)
                    .font(.system(size: 11, weight: .semibold)).foregroundStyle(.mint)
                content
            }
            .frame(width: presentation.available.width, alignment: .leading)
            .clipped()
            Image(systemName: "chevron.right")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.white.opacity(0.64)).frame(width: 10)
        }
        .frame(width: width, height: NoticeDisplay.bannerHeight)
        .background(Color.mint.opacity(highlighted ? 0.26 : 0.12), in: shape)
        .overlay { shape.strokeBorder(Color.mint.opacity(highlighted ? 0.95 : 0.29)) }
        .task(id: presentation.item.id) {
            guard !presentation.reduced, display.queue.elapsed < 0.15 else { return }
            highlighted = true
            await Task.yield()
            withAnimation(.easeOut(duration: 0.72)) { highlighted = false }
        }
    }

    @ViewBuilder private var content: some View {
        if display.readingStarted == nil {
            row(presentation.frame(at: display.queue.elapsed))
        } else if presentation.animates {
            TimelineView(.animation(minimumInterval: 1.0 / 30)) { _ in
                row(presentation.frame(at: display.queue.elapsed))
            }
        } else if let anchor = display.readingStarted, !presentation.pageChanges.isEmpty {
            // SwiftUI 会把最后一个日期视作时间表终点。另列结束时刻，让最后一段也触发绘制。
            let dates = [anchor] + (presentation.pageChanges + [presentation.duration]).map {
                anchor.addingTimeInterval($0 + 0.01)
            }
            TimelineView(.explicit(dates)) { _ in
                row(presentation.frame(at: display.queue.elapsed))
            }
        } else {
            row(presentation.frame(at: 0))
        }
    }

    @ViewBuilder private func row(_ frame: NoticePresentation.Frame) -> some View {
        let layout = presentation.layout
        if let side {
            // EmptyView 会连同 frame 一起消失。空侧也要保留真实占位，避免窗口库偏移摄像头。
            Color.clear
                .frame(width: max(layout.left?.width ?? 0, layout.right?.width ?? 0), height: layout.size.height)
                .overlay(alignment: side == .left ? .trailing : .leading) {
                    segment(side == .left ? frame.left : frame.right)
                }
                .padding(side == .left ? .trailing : .leading, 8)
        } else {
            HStack(spacing: layout.spacing) {
                segment(frame.left)
                segment(frame.right)
            }
            .frame(width: layout.size.width, height: layout.size.height)
        }
    }

    @ViewBuilder private func segment(_ part: NoticePresentation.Segment?) -> some View {
        if let part {
            HStack(spacing: NoticePresentation.gap) {
                if let icon = part.icon {
                    Text(Image(systemName: icon.symbolName))
                        .font(.system(size: 12, weight: .medium))
                        .fixedSize()
                        .frame(width: NoticePresentation.iconWidth)
                        .foregroundStyle(icon == .warning ? Color.orange : .mint)
                }
                if !part.text.isEmpty {
                    Text(verbatim: part.text)
                        .fixedSize()
                        .offset(x: -part.offset)
                        .frame(width: part.textWidth, alignment: .leading)
                        .clipped()
                        .contentTransition(.opacity)
                        .animation(presentation.reduced ? .easeOut(duration: 0.12) : nil, value: part.text)
                }
                if let progress = part.progress {
                    if part.progressWidth > 12 {
                        Capsule().fill(.white.opacity(0.25)).frame(width: part.progressWidth, height: 4)
                            .overlay(alignment: .leading) {
                                Capsule().fill(.mint).frame(width: part.progressWidth * progress)
                            }
                    } else {
                        Circle().stroke(.white.opacity(0.25), lineWidth: 2)
                            .overlay { Circle().trim(from: 0, to: progress).stroke(.mint, lineWidth: 2).rotationEffect(.degrees(-90)) }
                            .frame(width: 10, height: 10).padding(1)
                    }
                }
                if let value = part.value {
                    Text(verbatim: value).font(Font(NoticePresentation.numberFont)).monospacedDigit()
                        .foregroundStyle(.mint).minimumScaleFactor(0.4)
                        .frame(width: part.valueWidth, alignment: .trailing)
                }
            }
            .frame(width: part.size.width, height: part.size.height)
            .clipped()
        }
    }
}
