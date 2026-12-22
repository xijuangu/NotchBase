import SwiftUI

@MainActor
private final class StubModule: NotchModule {
    let id: String
    let title = "模块"
    let icon = "cube"
    let side: CompactSide?
    var visibility: [Bool] = []

    init(_ id: String, side: CompactSide? = .leading) {
        self.id = id
        self.side = side
    }

    func makeExpandedView() -> AnyView { AnyView(EmptyView()) }
    func makeCompactLeadingView() -> AnyView? { side == .leading ? makeExpandedView() : nil }
    func makeCompactTrailingView() -> AnyView? { side == .trailing ? makeExpandedView() : nil }
    func panelVisibilityDidChange(isVisible: Bool) { visibility.append(isVisible) }
}

@main
struct LayoutChecks {
    @MainActor
    static func main() {
        let suite = "dev.notchbase.layout-checks." + UUID().uuidString
        let store = UserDefaults(suiteName: suite)!
        defer { store.removePersistentDomain(forName: suite) }
        store.set(12, forKey: "settings.hoverDelay")
        store.set(-1, forKey: "settings.hideDelay")
        let settings = AppSettings(defaults: store)
        precondition(settings.hoverDelay == 0 && settings.hideDelay == 500)
        precondition(!settings.alwaysShowCompact)
        settings.alwaysShowCompact = true
        precondition(AppSettings(defaults: store).alwaysShowCompact)
        settings.alwaysShowCompact = false
        precondition(!AppSettings(defaults: store).alwaysShowCompact)
        settings.showStatusItem = false
        settings.hoverMode = .off
        precondition(settings.showStatusItem)
        store.set(false, forKey: "settings.showStatusItem")
        precondition(AppSettings(defaults: store).showStatusItem)
        settings.hideDelay = 2000
        settings.hoverDelay = 300
        let storedSettings = AppSettings(defaults: store)
        precondition(storedSettings.hideDelay == 2000 && storedSettings.hoverDelay == 300)

        let a = StubModule("a")
        let b = StubModule("b")
        let c = StubModule("c", side: .trailing)
        let registry = ModuleRegistry(defaults: store)
        registry.register(a)
        registry.register(b)
        registry.register(c)
        registry.move(a, by: -1)
        registry.move(c, by: 1)
        precondition(registry.enabledModules.map(\.id) == ["a", "b", "c"])
        registry.move(b, by: -1)
        let restored = ModuleRegistry(defaults: store)
        for id in ["c", "new", "a", "b"] { restored.register(StubModule(id)) }
        precondition(restored.enabledModules.map(\.id) == ["b", "a", "c", "new"])

        func slot(_ side: CompactSide) -> String? {
            CompactContent.resolve(registry.enabledModules, settings: settings, side: side)?.moduleID
        }
        precondition(slot(.leading) == "b" && slot(.trailing) == "c")
        settings.trailing = "b"
        precondition(slot(.leading) == "a" && slot(.trailing) == "b")
        settings.leading = ""
        precondition(slot(.leading) == nil && AppSettings(defaults: store).leading == "")
        settings.leading = nil
        precondition(AppSettings(defaults: store).leading == nil)
        registry.setEnabled(false, for: b)
        precondition(slot(.trailing) == nil)
        registry.setEnabled(true, for: b)
        precondition(slot(.trailing) == "b")

        let pages = PageLayout(defaults: store)
        precondition(pages.pageCount == 1)
        pages.setPageCount(99)
        precondition(pages.pageCount == 6)
        pages.setPageIndex(12, forModuleID: b.id)
        precondition(pages.pageIndex(forModuleID: b.id) == 5)
        pages.setCurrentPage(5)
        pages.beginPresentation()
        precondition(pages.currentPage == 0)
        func presentPage() { registry.present(Set(pages.visibleModules(in: registry).map(\.id))) }
        presentPage()
        presentPage()
        precondition(a.visibility == [true] && c.visibility == [true] && b.visibility.isEmpty)
        pages.rememberPage = true
        pages.turnPage(by: 9)
        presentPage()
        precondition(a.visibility == [true, false] && b.visibility == [true])
        registry.setEnabled(false, for: b)
        registry.setEnabled(true, for: b)
        registry.present([])
        precondition(b.visibility == [true, false, true, false])
        let reopened = PageLayout(defaults: store)
        reopened.beginPresentation()
        precondition(reopened.currentPage == 5 && reopened.visibleModules(in: registry).map(\.id) == ["b"])
        reopened.setPageCount(2)
        precondition(reopened.currentPage == 1 && reopened.pageIndex(forModuleID: b.id) == 1)
        reopened.setPageCount(0)
        precondition(reopened.pageCount == 1 && reopened.currentPage == 0)
        precondition(PageLayout(defaults: store).pageIndex(forModuleID: b.id) == 0)
        let legacy = StubModule("org.example.legacy", side: nil)
        registry.registerPlugin(legacy)
        settings.leading = legacy.id
        guard slot(.leading) == legacy.id else { print("缺少旧模块的手动紧凑入口"); exit(1) }
        settings.leading = nil
        precondition(slot(.leading) != legacy.id, "图标回退只用于手动固定")
        checkPageGroups()
        print("布局检查通过 · 菜单入口、延时、顺序、紧凑提示、自动分组、页内移动、分页、持久化、模块按需启停")
    }

    @MainActor
    private static func checkPageGroups() {
        let suite = "dev.notchbase.page-groups." + UUID().uuidString
        let store = UserDefaults(suiteName: suite)!
        defer { store.removePersistentDomain(forName: suite) }
        let registry = ModuleRegistry(defaults: store)
        let pages = PageLayout(defaults: store)
        let modules = ["a", "b", "c", "d", "e"].map { StubModule($0) }
        for module in modules { registry.register(module) }
        pages.setPageCount(4)
        pages.setPageIndex(2, forModuleID: "b")
        pages.setPageIndex(2, forModuleID: "e")
        registry.setEnabled(false, for: modules[2])
        func groups() -> [[String]] { pages.modulesByPage(in: registry).map { $0.map(\.id) } }
        precondition(groups() == [["a", "d"], [], ["b", "e"], []])
        pages.moveWithinPage(modules[3], by: -1, in: registry)
        pages.moveWithinPage(modules[3], by: -1, in: registry)
        pages.moveWithinPage(modules[2], by: 1, in: registry)
        precondition(registry.modules.map(\.id) == ["d", "b", "c", "a", "e"])
        registry.setEnabled(true, for: modules[2])
        pages.setPageIndex(1, forModuleID: "a")
        precondition(groups() == [["d", "c"], ["a"], ["b", "e"], []])
        let restored = ModuleRegistry(defaults: store)
        for module in modules.reversed() { restored.register(StubModule(module.id)) }
        let reopened = PageLayout(defaults: store)
        for (index, ids) in groups().enumerated() {
            reopened.setCurrentPage(index)
            precondition(reopened.visibleModules(in: restored).map(\.id) == ids)
        }
        pages.setPageCount(2)
        precondition(groups() == [["d", "c"], ["b", "a", "e"]])
        pages.setPageCount(1)
        precondition(groups() == [["d", "b", "c", "a", "e"]])
    }
}
