import NotchBaseSDK
import SwiftUI

@MainActor
final class PagesModule: AdaptiveCardModule, ConfigurableModule, ObservableObject {
    let id = "org.example.pages"
    let title = "分组清单"
    let summary = "每次查看两项，切换分组时保持按钮位置"
    let icon = "list.bullet"
    let items = ["备份资料", "检查进度", "整理收件箱"]
    @Published var page = 0
    @Published var showCount = true

    func makeExpandedView() -> AnyView { AnyView(ListCard(model: self)) }
    func makeCompactLeadingView() -> AnyView? {
        guard showCount else { return nil }
        return AnyView(CompactSummary(model: self, title: "清单") { "\($0.items.count) 项" })
    }

    func makeSettingsView() -> AnyView {
        AnyView(PreferenceGroup("清单") {
            PreferenceRow { PreferenceToggle("显示条目数量", isOn: Binding(
                get: { self.showCount }, set: { self.showCount = $0 }
            )) }
        })
    }

    func restoreDefaults() { showCount = true }
}
