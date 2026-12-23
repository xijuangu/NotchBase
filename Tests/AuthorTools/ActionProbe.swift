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
    private var cardAction: (@MainActor @Sendable (String) -> Bool)?
    private let checkWindow = ProcessInfo.processInfo.environment["PROBE_EDITOR"] == "1"

    init() {
        if checkWindow {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [self] in
                guard cardAction?("edit") == true else { exit(2) }
                NSApp.terminate(nil)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 6) { exit(3) }
        }
    }

    func connect(to host: any ModuleHost) { self.host = host }
    func activationDidChange(isActive: Bool) {
        enabled = isActive
        if isActive {
            if let cardAction {
                guard !cardAction("edit") else { print("stale card executed"); exit(2) }
                print("PASS rejected stale card")
            }
            precondition(host?.presentEditor(title: "自动弹出", content: AnyView(Text("忽略"))) == false)
        }
    }

    var moduleActions: [ModuleAction] {
        guard enabled else { return [] }
        return [ModuleAction(id: "edit", title: "输入", icon: icon) { [weak self] in
            guard let self, let host, host.presentEditor(title: "输入", content: AnyView(Text("编辑"))) else {
                fatalError("用户操作未打开编辑器")
            }
            if checkWindow {
                guard let editor = NSApp.windows.first(where: { $0.isVisible && $0.title == title + " · 输入" }),
                      let preview = NSApp.windows.first(where: { $0.isVisible && $0.title.contains("模块预览") })
                else { exit(4) }
                @MainActor func front() -> NSWindow? {
                    NSApp.orderedWindows.first { $0 === editor || $0 === preview }
                }
                preview.makeKeyAndOrderFront(nil)
                guard front() === preview else { exit(5) }
                guard !host.presentEditor(title: "重复", content: AnyView(Text("重复"))),
                      front() === editor, editor.title == title + " · 输入" else {
                    print("original editor stayed behind preview")
                    exit(6)
                }
                print("PASS original editor brought forward")
            } else {
                precondition(!host.presentEditor(title: "重复", content: AnyView(Text("重复"))))
            }
            host.dismissEditor()
            print("PASS editor requested by action")
        }]
    }

    func makeExpandedView() -> AnyView { AnyView(Card(module: self)) }

    private struct Card: View {
        let module: StarterModule
        @Environment(ModuleAction.perform) private var perform
        var body: some View {
            module.cardAction = perform
            return Button("输入") { _ = perform("edit") }
        }
    }
}
