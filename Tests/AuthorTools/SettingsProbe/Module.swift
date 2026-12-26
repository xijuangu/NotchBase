import NotchBaseSDK
import SwiftUI

/// 独立使用设置入口，避免通知能力或主工程的类型引用影响最低版本检查。
@MainActor
final class SettingsProbe: ConfigurableModule, HostedModule, ModuleActionProviding {
    let id = "org.example.settings-probe"
    let title = "设置示例"
    let icon = "gear"
    private weak var host: (any ModuleSettingsHost)?

    func connect(to host: any ModuleHost) { self.host = host as? any ModuleSettingsHost }
    func makeExpandedView() -> AnyView { AnyView(Button("打开设置", action: open)) }
    func makeSettingsView() -> AnyView { AnyView(Text("设置内容")) }
    func restoreDefaults() {}
    var moduleActions: [ModuleAction] {
        [.init(id: "settings", title: "打开设置", icon: icon) { [weak self] in
            self?.host?.dismissEditor()
            self?.open()
        }]
    }

    private func open() {
        guard let host, host.requestSettings(), !host.requestSettings() else {
            fatalError("卡片应能打开自己的设置，进入设置后不能再次请求")
        }
        print("PASS ModuleSettingsHost")
    }
}
