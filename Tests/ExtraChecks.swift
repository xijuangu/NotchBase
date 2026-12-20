import SwiftUI

@MainActor
private final class TestEditor: ModuleEditorPresenting {
    var opened: String?
    func open(owner: String, title: String, content: AnyView) -> Bool {
        guard opened == nil else { return false }
        opened = owner
        return true
    }
    func close(owner: String) { if owner == opened { opened = nil } }
}

@main
enum ExtraChecks {
    @MainActor
    static func main() {
        let name = "dev.notchbase.extras." + UUID().uuidString
        let store = UserDefaults(suiteName: name)!
        defer { store.removePersistentDomain(forName: name) }
        func make() -> ModuleRegistry {
            let registry = ModuleRegistry(defaults: store)
            BuiltInModules.register(in: registry, defaults: store)
            ExtraModules.register(in: registry, defaults: store)
            return registry
        }
        let registry = make()
        let extras = ["project-terminal", "quick-access", "text-shelf", "focus-timer", "battery", "calendar", "music"]
        let layout = PageLayout(defaults: store)
        precondition(registry.enabledModules.map(\.id) == ["system-monitor", "file-shelf"])
        precondition(Array(registry.modules.dropFirst().map(\.id).dropFirst()) == extras)
        precondition(FileTransfer.textReceiver(in: registry, layout: layout) == nil)
        precondition(FileTransfer.receiver(in: registry, layout: layout)?.id == "file-shelf")
        let editor = TestEditor()
        let runtime = ModuleRuntime(registry: registry, editor: editor) { _, _, _ in true }
        runtime.connect()
        let session = PanelSession()
        session.performAction = { [weak runtime] id, key in
            runtime?.perform(.init(moduleID: id, actionID: key)) ?? false
        }
        precondition(!session.performAction("project-terminal", "open"))
        for module in registry.modules.dropFirst(2) {
            precondition(!module.isEnabledByDefault && module is any ConfigurableModule)
            _ = module.makeExpandedView()
            _ = (module as! any ConfigurableModule).makeSettingsView()
            registry.setEnabled(true, for: module)
        }
        precondition(runtime.groups.count == 9)
        precondition(FileTransfer.receiver(in: registry, layout: layout)?.id == "file-shelf")
        guard let shelf = FileTransfer.textReceiver(in: registry, layout: layout) as? TextShelfModule,
              let terminal = registry.modules.first(where: { $0.id == "project-terminal" }) as? TerminalModule
        else { fatalError("缺少工作模块") }
        precondition(terminal.tabs.isEmpty && shelf.receiveText("    let number = 2"))
        precondition(shelf.disableWarning != nil)
        precondition(!session.performAction("quick-access", "edit"))
        precondition(session.performAction(shelf.id, "edit") && editor.opened == shelf.id)
        precondition(session.performAction(terminal.id, "open") && terminal.tabs.isEmpty)
        registry.setEnabled(false, for: shelf)
        precondition(editor.opened == nil && shelf.entries.isEmpty)
        precondition(!session.performAction(shelf.id, "new"))
        let initial = registry.modules.map(\.id)
        let timer = registry.modules.first { $0.id == "focus-timer" }!
        registry.move(timer, by: -1, enabledOnly: true)
        precondition(registry.modules[4].id == shelf.id && registry.modules[3].id == timer.id)
        registry.move(timer, by: 1, enabledOnly: true)
        precondition(registry.modules.map(\.id) == initial)
        let restarted = make()
        precondition(restarted.enabledIDs == registry.enabledIDs && restarted.modules.map(\.id) == initial)
        precondition((restarted.modules[2] as! TerminalModule).tabs.isEmpty)
        registry.shutdown()
        layout.setPageCount(2)
        layout.setPageIndex(1, forModuleID: shelf.id)
        for module in restarted.modules {
            precondition(restarted.canRemove(module) && restarted.remove(module))
        }
        precondition(restarted.enabledIDs.isEmpty && restarted.modules.isEmpty)
        restarted.shutdown()
        let empty = make()
        precondition(empty.modules.isEmpty && empty.removedBundles.map(\.id) == initial)
        precondition(!empty.register(timer))
        for id in initial.reversed() {
            precondition(empty.restore(id) && !empty.restore(id))
        }
        precondition(empty.enabledIDs == Set(initial) && empty.modules.map(\.id) == initial)
        precondition(PageLayout(defaults: store).pageIndex(forModuleID: shelf.id) == 1)
        precondition((empty.modules[2] as! TerminalModule).tabs.isEmpty)
        precondition((empty.modules[4] as! TextShelfModule).entries.isEmpty)
        empty.shutdown()
        let restored = make()
        precondition(restored.enabledIDs.count == 9 && restored.removedBundles.isEmpty)
        restored.shutdown()
        precondition(!session.performAction(terminal.id, "open"))
        print("模块集成通过 · 默认两张、七个可选、九张全移除与重启逆序恢复、启用持久化、跳过停用项排序、路由、编辑冲突及停用清理")
    }
}
