import NotchBaseSDK
import SwiftUI

/// 测试包经标准入口加载。用公开操作的标题回读探针计数，宿主无需测试专用接口。
@MainActor
final class PanelProbe: ModuleActionProviding, ObservableObject {
    let id = "org.example.panel-probe"
    let title = "面板采样"
    let icon = "gauge"
    private var starts = 0, stops = 0, shows = 0, hides = 0, views = 0
    @Published private(set) var updates = 0

    private var task: Task<Void, Never>?

    func activationDidChange(isActive: Bool) {
        precondition(task == nil && isActive == (starts == stops))
        if isActive { starts += 1 } else { stops += 1 }
    }

    func panelVisibilityDidChange(isVisible: Bool) {
        precondition(starts > stops && isVisible == (task == nil))
        if isVisible {
            shows += 1
            task = Task { [weak self] in
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
                    guard let self, !Task.isCancelled else { return }
                    updates += 1
                }
            }
        } else {
            hides += 1
            task?.cancel()
            task = nil
        }
    }

    func makeExpandedView() -> AnyView {
        views += 1
        return AnyView(Card(model: self))
    }

    private struct Card: View {
        @ObservedObject var model: PanelProbe
        var body: some View {
            Text("采样 \(model.updates)").monospacedDigit().frame(height: 160)
        }
    }

    var moduleActions: [ModuleAction] {
        let values = [starts, stops, shows, hides, views, updates]
        return [ModuleAction(id: "sample", title: values.map(String.init).joined(separator: " "), icon: icon) {}]
    }
}
