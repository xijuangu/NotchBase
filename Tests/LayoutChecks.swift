import SwiftUI

@MainActor
private class StubModule: NotchModule {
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

@MainActor
private final class TransferModule: StubModule, ModuleLayoutProviding {
    var space: ModuleAllocation?
    var request = ModuleSize(width: 560, height: 128)
    var requiredHeight: CGFloat = 78
    override func makeExpandedView() -> AnyView { AnyView(Color.clear.frame(height: requiredHeight)) }
    func idealSize(in space: ModuleSpace) -> ModuleSize {
        space.surface == .card ? request : .init(width: 180, height: 36)
    }
    func layoutDidChange(_ allocation: ModuleAllocation) { space = allocation }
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
        precondition(settings.panelWidth == .standard)
        for tier in PanelWidth.allCases {
            settings.panelWidth = tier
            precondition(AppSettings(defaults: store).panelWidth == tier)
        }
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

        let transfer = TransferModule("transfer")
        registry.register(transfer)
        settings.leading = transfer.id
        let session = PanelSession()
        session.compactSplit = true
        session.compactAvailable = CGSize(width: 101, height: 21)
        let ids = CompactContent.arrange(registry: registry, settings: settings, session: session)
        precondition(ids == [transfer.id, b.id] && session.compactOffset == 0)
        precondition(transfer.space?.size == CGSize(width: 101, height: 21))
        session.compactSplit = false
        session.compactAvailable = CGSize(width: 300, height: 21)
        _ = CompactContent.arrange(registry: registry, settings: settings, session: session)
        precondition(transfer.space?.size == CGSize(width: 180, height: 21) && session.compactOffset == 82)
        let preview = NSHostingView(rootView: CompactSlotView(registry: registry, settings: settings, side: .leading))
        precondition(preview.fittingSize == CGSize(width: 109, height: 21), "设置预览保留单侧空间和 8 点边距")
        precondition(transfer.space?.size.width == 180, "设置预览不得改写真实指示的分配")
        settings.leading = nil
        registry.setEnabled(false, for: transfer)
        _ = CompactContent.arrange(registry: registry, settings: settings, session: session)
        precondition(session.compactOffset == 0)

        let pages = PageLayout(defaults: store)
        let content = CGSize(width: 600, height: 340)
        func measure(_ tier: PanelWidth, _ screen: CGSize = content, scrollbar: CGFloat = 0) -> PageMeasurement {
            PageMeasurement(modules: pages.visibleModules(in: registry), tier: tier,
                            available: screen, scrollbar: scrollbar)
        }
        precondition(measure(.wide).contentWidth == 354, "停用卡片不会撑宽普通页面")
        registry.setEnabled(true, for: transfer)
        precondition(measure(.standard).contentWidth == 354)
        precondition(measure(.medium).contentWidth == 480)
        let wide = measure(.wide)
        precondition(wide.contentWidth == 560 && wide.frameWidth == 586)
        precondition(wide.minimumHeight(for: transfer) == 128 && wide.minimumHeight(for: a) == nil)
        func measuredHeight() -> CGFloat {
            let view = ModuleCardView(module: transfer, registry: registry, session: session, measurement: wide)
            return NSHostingView(rootView: view.frame(width: wide.frameWidth)).fittingSize.height
        }
        let short = measuredHeight()
        transfer.requiredHeight = 165
        precondition(measuredHeight() == short + 37, "必要内容可以高于理想高度")
        precondition(measure(.wide, CGSize(width: 435, height: 340), scrollbar: 15).contentWidth == 420)
        transfer.request = ModuleSize(width: .nan, height: .infinity)
        precondition(measure(.wide).contentWidth == 354 && measure(.wide).minimumHeight(for: transfer) == nil)
        transfer.request = ModuleSize(width: 1500, height: 1000)
        precondition(measure(.wide).contentWidth == 600 && measure(.wide).minimumHeight(for: transfer)! < 340)
        pages.setPageCount(2)
        pages.setPageIndex(1, forModuleID: transfer.id)
        precondition(measure(.wide).contentWidth == 354, "只为当前页申请空间")
        registry.setEnabled(false, for: transfer)
        pages.setPageCount(1)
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
