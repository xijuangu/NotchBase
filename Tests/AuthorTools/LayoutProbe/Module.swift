import NotchBaseSDK
import SwiftUI

/// 预设的模拟 ID 与分侧区域均返回合法值。只有真正发布到连续行的事件会触发诊断。
@MainActor
final class LayoutProbe: CompactNoticeProviding, ModuleLayoutProviding {
    let id = "org.example.layout-probe"
    let title = "尺寸诊断"
    let icon = "ruler"
    private var ticket: UUID?

    func makeExpandedView() -> AnyView { AnyView(Text(title)) }
    func makeCompactLeadingView() -> AnyView? { AnyView(Image(systemName: icon)) }
    func connect(to host: any ModuleHost) {
        ticket = (host as? any CompactNoticeHost)?.post(.init(right: .init(text: "完成")))?.id
        precondition(ticket != nil)
        if CommandLine.arguments.contains("dev") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                NSApp.windows.first { $0.isVisible }?.performClose(nil)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 6) { exit(3) }
        }
    }

    func idealSize(in space: ModuleSpace) -> ModuleSize {
        if space.surface == .indicator && !space.isSplit { return .init(width: 0, height: 18) }
        if space.surface == .notice && !space.isSplit && space.noticeID == ticket {
            return .init(width: .nan, height: -.infinity)
        }
        return .init()
    }

    func layoutDidChange(_ allocation: ModuleAllocation) {
        let space = allocation.space, size = allocation.size
        if space.surface == .indicator && !space.isSplit {
            precondition(size == CGSize(width: 16, height: 18))
        }
        if space.surface == .notice && !space.isSplit && space.noticeID == ticket {
            precondition(size.width > 0 && size.width < space.available.width &&
                         size.height > 0 && size.height <= space.available.height)
            print("PASS continuous fallback")
        }
    }
}
