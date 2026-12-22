import NotchBaseSDK
import SwiftUI

/// Exercise the same public action from a card button, the preview and a scripted test.
@MainActor
final class StarterModule: ModuleActionProviding, HostedModule {
    let id = "org.example.interaction"
    let title = "临时输入"
    let icon = "pencil"
    private weak var host: (any ModuleHost)?
    private var enabled = false

    func connect(to host: any ModuleHost) { self.host = host }
    func activationDidChange(isActive: Bool) {
        enabled = isActive
        if isActive {
            precondition(host?.presentEditor(title: "自动弹出", content: AnyView(Text("忽略"))) == false)
        }
    }

    var moduleActions: [ModuleAction] {
        guard enabled else { return [] }
        return [ModuleAction(id: "edit", title: "输入", icon: icon) { [weak self] in
            guard let self, let host, host.presentEditor(title: "输入", content: AnyView(Text("编辑"))) else {
                fatalError("用户操作未打开编辑器")
            }
            precondition(!host.presentEditor(title: "重复", content: AnyView(Text("重复"))))
            host.dismissEditor()
            print("PASS editor requested by action")
        }]
    }

    func makeExpandedView() -> AnyView { AnyView(Card()) }

    private struct Card: View {
        @Environment(ModuleAction.perform) private var perform
        var body: some View { Button("输入") { _ = perform("edit") } }
    }
}
