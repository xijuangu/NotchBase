import SwiftUI

@MainActor
private final class TestEditor: ModuleEditorPresenting {
    var isEditing: Bool { opened != nil }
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
    static func main() async throws {
        let name = "dev.notchbase.extras." + UUID().uuidString
        let store = UserDefaults(suiteName: name)!
        defer { store.removePersistentDomain(forName: name) }
        let shelves = URL.temporaryDirectory.appending(path: name, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: shelves) }
        func make() -> ModuleRegistry {
            InitialLayout.prepare(in: store)
            let registry = ModuleRegistry(defaults: store)
            BuiltInModules.register(in: registry, defaults: store, shelfDirectory: shelves)
            ExtraModules.register(in: registry, defaults: store, shelfDirectory: shelves)
            return registry
        }

        let first = make()
        let pages = PageLayout(defaults: store)
        let expected = [["system-monitor", "file-shelf", "text-shelf"],
                        ["focus-timer", "quick-access", "dev.notchbase.ai-quota"], ["calendar"]]
        precondition(pages.modulesByPage(in: first).map { $0.map(\.id) } == expected)
        precondition(pages.currentPage == 0 && !pages.rememberPage)
        precondition((first.modules[1] as! FileShelfModule).options.restoreOnLaunch)
        precondition((first.modules[2] as! TextShelfModule).options.restoreOnLaunch)
        precondition((first.modules[6] as! CalendarModule).connection == .offline)
        let quick = first.modules[4]
        pages.moveWithinPage(quick, by: -1, in: first)
        pages.setPageIndex(1, forModuleID: "text-shelf")
        pages.setPageCount(2)
        first.setEnabled(false, for: first.modules[0])
        precondition(first.remove(first.modules[6]))
        first.shutdown()
        let again = make()
        let groups = PageLayout(defaults: store).modulesByPage(in: again)
        precondition(groups.map { $0.map(\.id) } == [["file-shelf"], ["text-shelf", "quick-access", "focus-timer", "dev.notchbase.ai-quota"]])
        precondition(again.removedBundles.map(\.id) == ["calendar"])
        again.shutdown()
        store.removePersistentDomain(forName: name)
        // 旧版只有分页或开关记录时，也应保持原配置。
        store.set(4, forKey: "pages.count")
        InitialLayout.prepare(in: store)
        precondition(PageLayout(defaults: store).pageCount == 4 && store.object(forKey: "modules.order") == nil)
        store.removePersistentDomain(forName: name)
        // 旧版本启用、移除和配置的已退役模块都不应重现。
        store.set(["battery": true, "project-terminal": true], forKey: "modules.enabledOverrides")
        store.set(["music"], forKey: "modules.removed")
        let legacy = Data(#"{"destination":"builtIn","personalZsh":true}"#.utf8)
        store.set(legacy, forKey: "modules.options.project-terminal")
        let registry = make()
        precondition(registry.removedBundles.isEmpty && !registry.restore("music"))
        let extras = ["quick-access", "text-shelf", "focus-timer", "calendar", "dev.notchbase.ai-quota"]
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
        precondition(runtime.groups.count == 7)
        precondition(FileTransfer.receiver(in: registry, layout: layout)?.id == "file-shelf")
        guard let shelf = FileTransfer.textReceiver(in: registry, layout: layout) as? TextShelfModule else { fatalError("缺少工作模块") }
        precondition(shelf.receiveText("    let number = 2"))
        precondition(shelf.options.restoreOnLaunch && shelf.disableWarning == nil)
        precondition(!session.performAction("quick-access", "edit"))
        precondition(session.performAction(shelf.id, "edit") && editor.opened == shelf.id)
        registry.setEnabled(false, for: shelf)
        precondition(editor.opened == nil && shelf.entries.isEmpty)
        precondition(!session.performAction(shelf.id, "new"))
        let initial = registry.modules.map(\.id)
        let timer = registry.modules.first { $0.id == "focus-timer" }!
        registry.move(timer, by: -1, enabledOnly: true)
        precondition(registry.modules[3].id == shelf.id && registry.modules[2].id == timer.id)
        registry.move(timer, by: 1, enabledOnly: true)
        precondition(registry.modules.map(\.id) == initial)
        let restarted = make()
        precondition(restarted.enabledIDs == registry.enabledIDs && restarted.modules.map(\.id) == initial)
        let resumed = restarted.modules[3] as! TextShelfModule
        restarted.setEnabled(true, for: resumed)
        precondition(resumed.entries.map(\.text) == ["    let number = 2"])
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
        let reinstalled = empty.modules[3] as! TextShelfModule
        precondition(reinstalled.options.restoreOnLaunch && reinstalled.entries.isEmpty)
        empty.shutdown()
        let restored = make()
        precondition(restored.enabledIDs.count == 7 && restored.removedBundles.isEmpty)
        restored.shutdown()
        precondition(store.data(forKey: "modules.options.project-terminal") == legacy)
        print("模块集成通过 · 首次七张三页、自定义布局保留、日历离线、暂存恢复、移除与重装、排序、路由和旧版升级")
    }
}
