import Foundation

/// 展开态面板的分页：每页放哪些模块。
///
/// 模块按 id 记在某一页上（`pages.assignments`），没有记录的模块在第一页。
/// 页数减少时，落在被删掉页面上的模块归到最后一页。
@MainActor
final class PageLayout: ObservableObject {
    enum Key {
        static let rememberPage = "pages.remember"
        static let lastPage = "pages.last"
        static let pageCount = "pages.count"
        static let assignments = "pages.assignments"
    }

    static let minPageCount = 1
    static let maxPageCount = 6

    /// 页数。
    @Published private(set) var pageCount: Int

    /// 面板当前显示的页，从 0 开始。
    @Published private(set) var currentPage = 0

    /// 只在用户开启记忆时保存最后一页。
    @Published var rememberPage: Bool {
        didSet {
            defaults.set(rememberPage, forKey: Key.rememberPage)
            if rememberPage { defaults.set(currentPage, forKey: Key.lastPage) }
        }
    }

    private var assignments: [String: Int]

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.rememberPage = defaults.bool(forKey: Key.rememberPage)
        let stored = defaults.integer(forKey: Key.pageCount)
        self.pageCount = stored <= 0 ? Self.minPageCount : min(stored, Self.maxPageCount)
        self.assignments = ModuleIdentity(defaults).currentValues(defaults.dictionary(forKey: Key.assignments) as? [String: Int] ?? [:])
    }

    func visibleModules(in registry: ModuleRegistry) -> [any NotchModule] {
        registry.enabledModules.filter { pageIndex(forModuleID: $0.id) == currentPage }
    }

    /// 设置按页展示启用项。空页保留位置，页内顺序与展开面板一致。
    func modulesByPage(in registry: ModuleRegistry) -> [[any NotchModule]] {
        var pages = Array(repeating: [any NotchModule](), count: pageCount)
        for module in registry.enabledModules {
            pages[pageIndex(forModuleID: module.id)].append(module)
        }
        return pages
    }

    func moveWithinPage(_ module: any NotchModule, by delta: Int, in registry: ModuleRegistry) {
        let page = pageIndex(forModuleID: module.id)
        registry.move(module, by: delta, enabledOnly: true) { pageIndex(forModuleID: $0.id) == page }
    }

    func beginPresentation() {
        setCurrentPage(rememberPage ? defaults.integer(forKey: Key.lastPage) : 0)
    }

    /// 模块所在页面下标。没有记录或记录已经越界时归到第一页。
    func pageIndex(forModuleID id: String) -> Int {
        rememberedPage(for: id) ?? 0
    }

    func rememberedPage(for id: String) -> Int? {
        guard let index = assignments[id], (0..<pageCount).contains(index) else { return nil }
        return index
    }

    func setPageIndex(_ index: Int, forModuleID id: String) {
        let clamped = min(max(index, 0), pageCount - 1)
        guard assignments[id] != clamped else { return }
        assignments[id] = clamped
        defaults.set(assignments, forKey: Key.assignments)
        objectWillChange.send()
    }

    func restoreSlot(_ old: String, as id: String) {
        assignments[id] = assignments.removeValue(forKey: old)
        defaults.set(assignments, forKey: Key.assignments)
        objectWillChange.send()
    }

    func forget(_ id: String) {
        guard assignments.removeValue(forKey: id) != nil else { return }
        defaults.set(assignments, forKey: Key.assignments)
        objectWillChange.send()
    }

    /// 临时定位不覆盖用户记住的上次浏览页。
    func reveal(_ moduleID: String) {
        revealPage(pageIndex(forModuleID: moduleID))
    }

    func revealPage(_ index: Int) {
        let page = min(max(index, 0), pageCount - 1)
        if currentPage != page { currentPage = page }
    }

    /// 翻到指定页，越界时停在边界。
    func setCurrentPage(_ index: Int) {
        let clamped = min(max(index, 0), max(pageCount - 1, 0))
        guard currentPage != clamped else { return }
        currentPage = clamped
        if rememberPage { defaults.set(clamped, forKey: Key.lastPage) }
    }

    /// 相对当前页翻 offset 页。
    func turnPage(by offset: Int) {
        setCurrentPage(currentPage + offset)
    }

    func setPageCount(_ count: Int) {
        let clamped = min(max(count, Self.minPageCount), Self.maxPageCount)
        guard clamped != pageCount else { return }
        pageCount = clamped
        defaults.set(clamped, forKey: Key.pageCount)
        setCurrentPage(currentPage)
        if rememberPage, defaults.integer(forKey: Key.lastPage) >= clamped {
            defaults.set(clamped - 1, forKey: Key.lastPage)
        }

        // 落在被删掉页面上的模块归到最后一页。
        var moved = false
        for (id, index) in assignments where index >= clamped {
            assignments[id] = clamped - 1
            moved = true
        }
        if moved {
            defaults.set(assignments, forKey: Key.assignments)
        }
    }
}
