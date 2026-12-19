import SwiftUI

@MainActor
private final class EditorSpy: ModuleEditorPresenting {
    var owner: String?
    var opens = 0
    func open(owner: String, title: String, content: AnyView) -> Bool {
        guard self.owner == nil || self.owner == owner else { return false }
        self.owner = owner
        opens += 1
        return true
    }
    func close(owner: String) {
        if self.owner == owner { self.owner = nil }
    }
}

@MainActor
private final class Card: HostedModule, ModuleActionProviding, TextDropReceiving {
    let id: String
    var title: String { id }
    let icon = "doc"
    weak var host: (any ModuleHost)?
    var connected = 0
    var canEdit = true
    var activity: [String] = []
    init(_ id: String) { self.id = id }
    func connect(to host: any ModuleHost) { connected += 1; self.host = host }
    func makeExpandedView() -> AnyView { AnyView(EmptyView()) }
    func receiveText(_ text: String) -> Bool { true }
    func activationDidChange(isActive: Bool) { activity.append(isActive ? "activate" : "deactivate") }
    func panelVisibilityDidChange(isVisible: Bool) { activity.append(isVisible ? "show" : "hide") }
    var moduleActions: [ModuleAction] {
        guard canEdit else { return [] }
        let action = ModuleAction(id: "edit", title: "编辑", icon: "pencil") { [weak self] in
            self?.host?.presentEditor(title: "编辑", content: AnyView(EmptyView()))
        }
        return [action, action]
    }
}

@main
struct RuntimeChecks {
    @MainActor
    static func main() {
        let suite = "dev.notchbase.runtime." + UUID().uuidString
        let store = UserDefaults(suiteName: suite)!
        defer { store.removePersistentDomain(forName: suite) }
        // 旧版和个性化构建可以交替使用。排序时不能抹掉暂时不可见的扩展。
        store.set(["a", "local-card", "b", "b"], forKey: "modules.order")
        store.set(["local-card": false], forKey: "modules.enabledOverrides")
        store.set(["b": 1, "local-card": 1], forKey: "pages.assignments")
        store.set(2, forKey: "pages.count")
        store.set(true, forKey: "pages.remember")
        store.set(1, forKey: "pages.last")
        store.set("local-card", forKey: "settings.trailing")
        let preferences = AppSettings(defaults: store)
        precondition(preferences.display == .automatic && preferences.trailing == "local-card")
        let layout = PageLayout(defaults: store)
        layout.beginPresentation()
        let reg = ModuleRegistry(defaults: store)
        let a = Card("a"), b = Card("b")
        reg.register(a)
        reg.register(b)
        let duplicate = Card("a")
        precondition(!reg.register(duplicate) && !reg.register(Card(" ")))
        reg.setEnabled(false, for: duplicate)
        precondition(reg.enabledModules.count == 2)
        precondition(FileTransfer.textReceiver(in: reg, layout: layout) === b)
        precondition(FileTransfer.receiver(in: reg, layout: layout) == nil)
        layout.reveal(a.id)
        precondition(layout.currentPage == 0 && store.integer(forKey: "pages.last") == 1)
        layout.beginPresentation()
        precondition(layout.currentPage == 1)
        reg.move(b, by: -1)
        let restored = ModuleRegistry(defaults: store)
        for id in ["local-card", "a", "b"] { restored.register(Card(id)) }
        precondition(restored.modules.map(\.id) == ["b", "local-card", "a"])
        precondition(restored.enabledModules.map(\.id) == ["b", "a"])
        precondition(PageLayout(defaults: store).pageIndex(forModuleID: "local-card") == 1)

        let editor = EditorSpy()
        var duration = Duration.zero
        var explicit = false
        let runtime = ModuleRuntime(registry: reg, editor: editor) { _, delay, userSelected in
            duration = delay
            explicit = userSelected
            return true
        }
        runtime.connect()
        runtime.connect()
        precondition(a.connected == 1 && b.connected == 1)
        precondition(a.host?.reveal(for: .zero) == false)
        precondition(a.host?.reveal(for: .seconds(80)) == true && duration == .seconds(10) && !explicit)
        precondition(a.host?.reveal(for: .milliseconds(10)) == true && duration == .seconds(1))
        precondition(a.host?.presentEditor(title: "拒绝自动聚焦", content: AnyView(EmptyView())) == false)
        let group = runtime.groups[1]
        precondition(group.title == "a" && group.entries.count == 2)
        precondition(runtime.perform(group.entries[0].key) && explicit)
        let edit = group.entries[1].key
        a.canEdit = false
        precondition(!runtime.perform(edit))
        a.canEdit = true
        precondition(runtime.perform(edit) && editor.owner == a.id && editor.opens == 1)
        b.host?.dismissEditor()
        precondition(editor.owner == a.id)
        reg.present(["a", "b"])
        reg.setEnabled(false, for: a)
        precondition(editor.owner == nil && !runtime.perform(edit))
        precondition(a.host?.reveal(for: .seconds(1)) == false && runtime.groups.count == 1)
        reg.shutdown()
        precondition(a.activity == ["activate", "show", "hide", "deactivate"])
        precondition(b.activity == a.activity && runtime.groups.isEmpty)
        precondition((store.dictionary(forKey: "modules.enabledOverrides") as? [String: Bool]) ==
                     ["local-card": false, "a": false])
        print("宿主检查通过 · 旧配置、扩展排序、文本路由、重复标识、临时展示、编辑授权与退出清理")
    }
}
