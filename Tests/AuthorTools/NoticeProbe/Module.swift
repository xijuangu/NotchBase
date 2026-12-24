import SwiftUI
import NotchBaseSDK

@MainActor
final class NoticeProbe: CompactNoticeProviding, ModuleActionProviding {
    let id = "org.example.notice-probe"
    let title = "构建进度"
    let summary = "演练单侧消息、进度更新和结果提醒"
    let icon = "hammer"
    weak var notices: (any CompactNoticeHost)?

    func connect(to host: any ModuleHost) { notices = host as? any CompactNoticeHost }
    func makeExpandedView() -> AnyView { AnyView(Button("开始演练", action: announce)) }
    var moduleActions: [ModuleAction] {
        [.init(id: "announce", title: "开始演练", icon: icon, action: announce)]
    }

    private func announce() {
        guard let host = notices, host.post(.init(right: .init(text: "构建完成"))) != nil else {
            fatalError("compactNotices unavailable")
        }
        host.post(.init(left: .init(text: "构建完成")))
        host.post(.init(left: .init(text: "已生成"), right: .init(text: "双端安装包")))
        let job = host.post(.init(left: .init(icon: .download, text: "下载"),
                                  right: .init(value: "68%", progress: 0.68)))
        precondition(job?.update(side: .right, value: "100%", progress: 1) == true)
        host.post(.init(left: .init(icon: .check, text: "下载完成"), right: .init(value: "182 MB")))
        host.post(.init(right: .init(text: "🧑🏽‍💻 NotchBase 的 Windows 和 macOS 安装包已经构建完成，可以开始验收了。")))
    }
}
