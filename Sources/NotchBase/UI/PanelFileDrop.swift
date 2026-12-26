import SwiftUI
#if canImport(NotchBaseSDK)
import NotchBaseSDK
#endif

/// 这里只绘制反馈。接收窗口和实际交付由 FileDropController 管理，动画不替换接收对象。
struct PanelFileDrop: View {
    @ObservedObject var session: PanelSession
    var topInset: CGFloat = 0
    @Environment(\.islandMotion) private var motion

    var body: some View {
        ZStack {
            if let prompt = session.dropPrompt {
                FileDropPrompt(title: prompt.title, symbol: prompt.symbol, topInset: topInset)
                    .transition(motion.promptTransition)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .allowsHitTesting(false)
        .animation(motion.feedback, value: session.dropPrompt)
    }
}

struct FileDropPrompt: View {
    let title: String
    let symbol: String
    let topInset: CGFloat

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: symbol).font(.system(size: 25, weight: .medium))
                .foregroundStyle(.mint).frame(width: 48, height: 48)
                .background(.mint.opacity(0.14), in: RoundedRectangle(cornerRadius: 13))
            VStack(alignment: .leading, spacing: 5) {
                Text("松开以添加到「\(title)」").font(.system(size: 14, weight: .semibold))
                Text("移出此区域可取消").font(.system(size: 11)).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.mint.opacity(0.06), in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.mint.opacity(0.7),
                 style: StrokeStyle(lineWidth: 1.5, dash: [6, 4])))
        .padding(13)
        .padding(.top, topInset)
        .background(.black, in: UnevenRoundedRectangle(bottomLeadingRadius: 20, bottomTrailingRadius: 20))
        .environment(\.colorScheme, .dark)
        .foregroundStyle(.white)
    }
}
