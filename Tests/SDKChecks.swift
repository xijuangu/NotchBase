import NotchBaseSDK
import SelectionCard
import SwiftUI

/// 仅使用 SDK 和示例的公开接口，不链接宿主、窗口库或基础模块。
@MainActor
private final class ProbeHost: ModuleHost {
    var durations: [Duration] = []
    var editorTitles: [String] = []
    var editorDismissals = 0
    var acceptsRequests = true

    func reveal(for duration: Duration) -> Bool {
        durations.append(duration)
        return acceptsRequests
    }

    func presentEditor(title: String, content: AnyView) -> Bool {
        editorTitles.append(title)
        return acceptsRequests
    }

    func dismissEditor() { editorDismissals += 1 }
}

@MainActor
private final class FileProbe: FileDropReceiving, ConfigurableModule {
    let id = "example.file-probe"
    let title = "测试"
    let icon = "tray"
    var received: [URL] = []

    func makeExpandedView() -> AnyView { AnyView(EmptyView()) }
    func makeSettingsView() -> AnyView { AnyView(EmptyView()) }
    func restoreDefaults() { received = [] }
    func receiveFiles(_ urls: [URL]) -> Bool {
        received = urls
        return !urls.isEmpty
    }
}

/// 偏好仅存入进程内的字典。
private final class MemoryDefaults: UserDefaults {
    private var values: [String: Data] = [:]

    override func data(forKey key: String) -> Data? { values[key] }
    override func set(_ value: Any?, forKey key: String) { values[key] = value as? Data }
    override func removeObject(forKey key: String) { values.removeValue(forKey: key) }
}

@main
struct SDKChecks {
    @MainActor
    static func main() {
        let sample = SelectionCard()
        let module: any NotchModule = sample
        precondition(module.id == "example.selection-count" && !module.isEnabledByDefault)
        precondition(module.makeCompactLeadingView() == nil && module.makeCompactTrailingView() == nil)
        _ = module.makeExpandedView()
        guard let text = module as? any TextDropReceiving,
              let hosted = module as? any HostedModule,
              let provider = module as? any ModuleActionProviding else { fatalError("示例接口缺失") }
        precondition(!(module is any FileDropReceiving))
        module.activationDidChange(isActive: true)
        module.panelVisibilityDidChange(isVisible: true)
        precondition(text.receiveText("👨‍👩‍👧‍👦文e\u{301}") && sample.characterCount == 3)
        precondition(!text.receiveText("") && sample.characterCount == 3)

        weak var releasedHost: ProbeHost?
        do {
            let host = ProbeHost()
            releasedHost = host
            hosted.connect(to: host)
            let actions = provider.moduleActions
            precondition(actions.map(\.id) == ["count", "show"])
            precondition(actions.allSatisfy { !$0.title.isEmpty && !$0.icon.isEmpty })
            precondition(host.editorTitles.isEmpty && host.durations.isEmpty)
            actions[1].action()
            precondition(host.durations == [.seconds(3)] && host.editorTitles.isEmpty)
            host.acceptsRequests = false
            actions[0].action()
            precondition(host.editorTitles == ["字符统计"] && host.editorDismissals == 0)
            precondition(sample.characterCount == 3)
        }
        precondition(releasedHost == nil)
        module.panelVisibilityDidChange(isVisible: false)
        module.activationDidChange(isActive: false)
        precondition(sample.characterCount == nil)

        let probe = FileProbe()
        let receiver: any FileDropReceiving = probe
        let configurable: any ConfigurableModule = probe
        precondition(receiver.isEnabledByDefault && receiver.summary.isEmpty)
        let files = [URL(fileURLWithPath: "/sample.txt")]
        precondition(receiver.receiveFiles(files) && probe.received == files)
        _ = configurable.makeSettingsView()
        configurable.restoreDefaults()
        precondition(probe.received.isEmpty)

        let defaults = MemoryDefaults()
        let store = ModuleSettingsStore(probe.id, initial: 5, defaults: defaults)
        let key = "modules.options." + probe.id
        precondition(store.load() == 5)
        store.save(7)
        precondition(ModuleSettingsStore(probe.id, initial: 5, defaults: defaults).load() == 7)
        defaults.set(Data([0xff]), forKey: key)
        precondition(store.load() == store.initial)
        store.save(store.initial)
        precondition(defaults.data(forKey: key) == nil)
        print("SDK 检查通过 · 独立导入、可选接口、偏好兼容、文字投放、快捷操作和宿主生命周期")
    }
}
