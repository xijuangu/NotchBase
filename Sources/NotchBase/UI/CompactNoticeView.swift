import SwiftUI
#if canImport(NotchBaseSDK)
import NotchBaseSDK
#endif

struct CompactNoticeView: View {
    @ObservedObject var display: NoticeDisplay
    let presentation: NoticePresentation
    var side: NoticeSide?

    var body: some View {
        let id = presentation.item.id
        Button { display.open(id) } label: {
            content
                .font(Font(NoticePresentation.font))
                .foregroundStyle(.white)
                .lineLimit(1)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: presentation.label))
        .accessibilityHint("打开来源卡片")
        .accessibilityIdentifier("compact-notice")
        .accessibilityHidden(side == .left ? presentation.layout.left == nil :
                             side == .right && presentation.layout.left != nil)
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
