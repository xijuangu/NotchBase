import NotchBaseSDK
import SwiftUI

/// 测试包经标准入口加载。用公开操作的标题回读探针计数，宿主无需测试专用接口。
@MainActor
final class PanelProbe: ModuleActionProviding, CompactNoticeProviding, ObservableObject {
    let id = "org.example.panel-probe"
    let title = "面板采样"
    let icon = "gauge"
    private var starts = 0, stops = 0, shows = 0, hides = 0, views = 0
    @Published private(set) var updates = 0

    private var task: Task<Void, Never>?
    private weak var notices: (any CompactNoticeHost)?
    private var connectedAtLaunch = false

    func connect(to host: any ModuleHost) { notices = host as? any CompactNoticeHost }

    // Only the temporary, re-identified standard application receives this token.
    // PanelPerformanceChecks and the installer continue to use in-memory counters.
    private lazy var report: URL? = {
        let env = ProcessInfo.processInfo.environment
        guard let token = env["NOTCHBASE_FULL_APP_PROBE"], UUID(uuidString: token) != nil else { return nil }
        let domain = "dev.notchbase.probe." + token
        let home = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(domain)
        guard Bundle.main.bundleIdentifier == domain, env["HOME"] == home.path, env["CFFIXED_USER_HOME"] == home.path,
              Bundle.main.bundleURL.deletingLastPathComponent().resolvingSymlinksInPath().path == home.path,
              URL.applicationSupportDirectory.path == home.appendingPathComponent("Library/Application Support").path
        else { return nil }
        return home.appendingPathComponent("observations").appendingPathComponent(self.id)
    }()

    private func recordTransition() {
        guard let report else { return }
        let counts = [Int(ProcessInfo.processInfo.processIdentifier), starts, stops, shows, hides, connectedAtLaunch ? 1 : 0]
        do { try JSONEncoder().encode(counts).write(to: report, options: .atomic) }
        catch { fatalError("无法写入临时采样结果") }
    }

    func activationDidChange(isActive: Bool) {
        precondition(task == nil && isActive == (starts == stops))
        if isActive && report != nil && starts == 0 {
            // Test a synchronous event on restore, then withdraw it before measuring steady state.
            connectedAtLaunch = notices?.post(.init(right: .init(text: "已启动")))?.cancel() == true
        }
        if isActive { starts += 1 } else { stops += 1 }
        recordTransition()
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
        recordTransition()
    }

    func makeCompactLeadingView() -> AnyView? {
        report == nil ? nil : AnyView(Card(model: self, compact: true))
    }

    func makeExpandedView() -> AnyView {
        views += 1
        return AnyView(Card(model: self))
    }

    private struct Card: View {
        @ObservedObject var model: PanelProbe
        var compact = false
        var body: some View {
            if compact {
                Text("\(model.updates % 100)").monospacedDigit().font(.caption2)
            } else {
                Text("采样 \(model.updates)").monospacedDigit().frame(height: 160)
            }
        }
    }

    var moduleActions: [ModuleAction] {
        let values = [starts, stops, shows, hides, views, updates]
        return [ModuleAction(id: "sample", title: values.map(String.init).joined(separator: " "), icon: icon) {}]
    }
}
