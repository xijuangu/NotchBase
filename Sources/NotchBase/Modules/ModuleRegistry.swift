import Foundation

/// 已注册模块的集合，以及它们的启用状态。
@MainActor
final class ModuleRegistry: ObservableObject {
    enum Key {
        static let removed = "modules.removed"
        static let order = ModuleIdentity.orderKey
        static let enabledOverrides = "modules.enabledOverrides"
    }

    /// 已注册模块按用户顺序排列，未排序的模块沿用注册顺序。
    @Published private(set) var modules: [any NotchModule] = []
    /// 已启用模块的 id。
    @Published private(set) var enabledIDs: Set<String> = []
    /// 同一标识重新启用或更新后，旧卡片保存的操作随上一次启用结束。
    private(set) var activationIDs: [String: UUID] = [:]

    /// 随应用交付的模块保留构造方法，移除后只保留名称和标识，不再持有实例。
    struct BundleEntry: Identifiable {
        let id: String
        let title: String
        fileprivate let acceptsPackage: Bool
        fileprivate let make: @MainActor () -> any NotchModule
    }
    enum IndependentPackage { case none, available, installed }
    private var catalog: [BundleEntry] = []
    private var pluginIDs: Set<String> = []
    private var removed: Set<String>
    var removedBundles: [BundleEntry] { catalog.filter { removed.contains($0.id) && !pluginIDs.contains($0.id) } }
    var didChangeInstallation: (() -> Void)?
    var didReleaseLegacySlot: ((String, String) -> Void)?
    var willEnable: ((any NotchModule) -> Void)?
    var didDisable: ((String) -> Void)?
    private var order: [String]
    private var presentedIDs: Set<String> = []
    private var pageIDs: Set<String> = []
    private var deliveringPresentation = false
    private var pendingPresentation: (visible: Set<String>, page: Set<String>)?
    private var enabledOverrides: [String: Bool]
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        removed = Set((defaults.stringArray(forKey: Key.removed) ?? []).map(ModuleIdentity.current))
        let identity = ModuleIdentity(defaults)
        var seen: Set<String> = []
        self.order = (defaults.stringArray(forKey: Key.order) ?? []).map(identity.layoutID).filter {
            !$0.isEmpty && seen.insert($0).inserted
        }
        self.enabledOverrides = identity.currentValues(defaults.dictionary(forKey: Key.enabledOverrides) as? [String: Bool] ?? [:])
    }

    /// 已启用的模块，按用户顺序排列。
    var enabledModules: [any NotchModule] {
        modules.filter { enabledIDs.contains($0.id) }
    }

    func bundle(_ id: String, _ title: String, installedPackages: Set<String>,
                make: @escaping @MainActor () -> any NotchModule) {
        bundle(id, title, package: installedPackages.contains(id) ? .installed : .available, make: make)
    }

    func bundle(_ id: String, _ title: String, package: IndependentPackage = .none,
                make: @escaping @MainActor () -> any NotchModule) {
        guard !catalog.contains(where: { $0.id == id }), !modules.contains(where: { $0.id == id }) else { return }
        catalog.append(BundleEntry(id: id, title: title, acceptsPackage: package != .none, make: make))
        // 升级前已有独立安装时，继续交给原生模块加载器核验和恢复。
        if package == .installed {
            if removed.insert(id).inserted { defaults.set(removed.sorted(), forKey: Key.removed) }
        } else {
            // 排序中可能还留有未安装的个人模块，或一份无法读取的旧安装记录。
            restoreLegacySlot(id)
        }
        guard !removed.contains(id) else { return }
        let module = make()
        precondition(module.id == id && module.title == title)
        _ = install(module)
    }

    func hasBundle(_ id: String) -> Bool { catalog.contains { $0.id == id } }

    // 2.9 曾同时记录两个来源。独立包不在时沿用随附版自己的位置和开关。
    private func restoreLegacySlot(_ id: String) {
        guard let old = order.first(where: { $0 != id && ModuleIdentity.current($0) == id }) else { return }
        order.removeAll { $0 == id }
        order = order.map { $0 == old ? id : $0 }
        enabledOverrides[id] = enabledOverrides.removeValue(forKey: old)
        defaults.set(order, forKey: Key.order)
        defaults.set(enabledOverrides, forKey: Key.enabledOverrides)
        didReleaseLegacySlot?(old, id)
    }

    func isBundled(_ module: any NotchModule) -> Bool {
        !pluginIDs.contains(module.id) && hasBundle(module.id)
    }

    func canRemove(_ module: any NotchModule) -> Bool {
        modules.contains { $0 === module } && isBundled(module)
    }

    @discardableResult
    func remove(_ module: any NotchModule) -> Bool {
        guard canRemove(module) else { return false }
        if let shelf = module as? any ShelfRestoring, !shelf.discardRestoredContent() { return false }
        saveOrder()
        setEnabled(false, for: module)
        presentedIDs.remove(module.id)
        removed.insert(module.id)
        defaults.set(removed.sorted(), forKey: Key.removed)
        modules.removeAll { $0 === module }
        didChangeInstallation?()
        return true
    }

    func availableForPlugin(_ id: String) -> Bool {
        guard !modules.contains(where: { $0.id == id }) else { return false }
        guard let entry = catalog.first(where: { $0.id == id }) else { return true }
        return entry.acceptsPackage && removed.contains(id)
    }

    func installedBundleTitle(forPackage id: String) -> String? {
        catalog.first { $0.id == id && $0.acceptsPackage && !removed.contains(id) }?.title
    }

    func isPlugin(_ module: any NotchModule) -> Bool {
        pluginIDs.contains(module.id) && modules.contains { $0 === module }
    }

    func shouldLoadPlugin(_ id: String) -> Bool { enabledOverrides[id] ?? true }

    func keepPluginDisabled(_ module: any NotchModule) {
        guard module is any DeferredModule, isPlugin(module) else { return }
        enabledOverrides[module.id] = false
        defaults.set(enabledOverrides, forKey: Key.enabledOverrides)
        objectWillChange.send()
    }

    @discardableResult
    func registerPlugin(_ module: any NotchModule) -> Bool {
        guard availableForPlugin(module.id) else { return false }
        pluginIDs.insert(module.id)
        guard install(module) else { pluginIDs.remove(module.id); return false }
        return true
    }

    /// 导入的模块按实例更新或移除。旧请求不能替换新实例或内置模块。
    @discardableResult
    func detach(_ module: any NotchModule, replacingWith next: (any NotchModule)? = nil) -> Bool {
        guard let index = modules.firstIndex(where: { $0 === module }),
              module is any ImportedModule || pluginIDs.contains(module.id),
              !canRemove(module), next == nil || next?.id == module.id else { return false }
        saveOrder()
        if let next {
            if isEnabled(module) {
                activationIDs[module.id] = nil
                if presentedIDs.contains(module.id) { module.panelVisibilityDidChange(isVisible: false) }
                module.activationDidChange(isActive: false)
                didDisable?(module.id)
            }
            modules[index] = next
            refreshEnabledIDs()
            didChangeInstallation?()
            updateActivation(of: next)
        } else {
            setEnabled(false, for: module)
            presentedIDs.remove(module.id)
            modules.remove(at: index)
            pluginIDs.remove(module.id)
            // 同一标识还可切回随附来源，保留它在用户布局里的位置。
            if hasBundle(module.id) {
                restoreLegacySlot(module.id)
            } else {
                order.removeAll { $0 == module.id }
                enabledOverrides[module.id] = nil
                defaults.set(order, forKey: Key.order)
                defaults.set(enabledOverrides, forKey: Key.enabledOverrides)
            }
            didChangeInstallation?()
        }
        return true
    }

    @discardableResult
    func restore(_ id: String) -> Bool {
        guard let entry = removedBundles.first(where: { $0.id == id }) else { return false }
        let module = entry.make()
        guard module.id == id, !modules.contains(where: { $0.id == id }) else { return false }
        removed.remove(id)
        defaults.set(removed.sorted(), forKey: Key.removed)
        enabledOverrides[id] = true
        defaults.set(enabledOverrides, forKey: Key.enabledOverrides)
        return install(module)
    }

    @discardableResult
    func register(_ module: any NotchModule) -> Bool {
        guard !catalog.contains(where: { $0.id == module.id }) else { return false }
        return install(module)
    }

    private func install(_ module: any NotchModule) -> Bool {
        guard !module.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !modules.contains(where: { $0.id == module.id }) else { return false }
        if let rank = order.firstIndex(of: module.id) {
            let i = modules.firstIndex { (order.firstIndex(of: $0.id) ?? Int.max) > rank }
            modules.insert(module, at: i ?? modules.count)
        } else {
            modules.append(module)
        }
        refreshEnabledIDs()
        didChangeInstallation?()
        updateActivation(of: module)
        return true
    }

    func isEnabled(_ module: any NotchModule) -> Bool {
        enabledIDs.contains(module.id) && modules.contains { $0 === module }
    }

    /// 紧凑指示也会收到可见回调。只有当前页视口内的卡片才能发起设置请求。
    func isCardVisible(_ module: any NotchModule) -> Bool {
        !deliveringPresentation && activationIDs[module.id] != nil && isEnabled(module)
            && pageIDs.contains(module.id) && presentedIDs.contains(module.id)
    }

    func setEnabled(_ enabled: Bool, for module: any NotchModule) {
        guard !(enabled && module is any DeferredModule), modules.contains(where: { $0 === module }),
              isEnabled(module) != enabled else { return }
        if !enabled {
            activationIDs[module.id] = nil
            if presentedIDs.contains(module.id) { module.panelVisibilityDidChange(isVisible: false) }
        }
        enabledOverrides[module.id] = enabled
        defaults.set(enabledOverrides, forKey: Key.enabledOverrides)
        refreshEnabledIDs()
        updateActivation(of: module)
        if !enabled { didDisable?(module.id) }
    }

    private func updateActivation(of module: any NotchModule) {
        let enabled = isEnabled(module)
        if enabled { willEnable?(module) }
        module.activationDidChange(isActive: enabled)
        // 面板已经打开时启用模块，不必等到下次展开才开始更新。
        if enabled && presentedIDs.contains(module.id) { module.panelVisibilityDidChange(isVisible: true) }
    }

    /// 同一份顺序用于设置、展开态和自动选择的紧凑指示。新模块默认排在已排序模块后面。
    func move(_ module: any NotchModule, by delta: Int, enabledOnly: Bool = false,
              matching includes: (any NotchModule) -> Bool = { _ in true }) {
        let positions = modules.indices.filter {
            (!enabledOnly || enabledIDs.contains(modules[$0].id)) && includes(modules[$0])
        }
        guard let i = positions.firstIndex(where: { modules[$0] === module }),
              delta == 1 || delta == -1, positions.indices.contains(i + delta) else { return }
        modules.swapAt(positions[i], positions[i + delta])
        saveOrder()
    }

    func saveOrder() {
        // 为已移除的模块和暂时不可见的个人扩展保留原位置。
        let known = Set(modules.map(\.id))
        var reordered = modules.map(\.id).makeIterator()
        order = order.map { known.contains($0) ? (reordered.next() ?? $0) : $0 }
        while let id = reordered.next() { order.append(id) }
        defaults.set(order, forKey: Key.order)
    }

    /// 只有实际出现在当前页或紧凑指示中的模块需要工作。两种形态共用的模块保持运行。
    func present(_ ids: Set<String>, page: Set<String> = []) {
        // 计时到期等回调可能立即切页。按实际送达的状态继续，跳过已被新页面取代的通知。
        if deliveringPresentation {
            pendingPresentation = (ids, page)
            return
        }
        guard ids != presentedIDs || page != pageIDs else { return }
        deliveringPresentation = true
        defer { deliveringPresentation = false }
        updatePresentation(ids, page: page)
        while let next = pendingPresentation {
            pendingPresentation = nil
            updatePresentation(next.visible, page: next.page)
        }
    }

    private func updatePresentation(_ ids: Set<String>, page: Set<String>) {
        pageIDs.formUnion(page)
        for module in enabledModules {
            let id = module.id
            let visible = ids.contains(id)
            if visible != presentedIDs.contains(id) {
                if visible { presentedIDs.insert(id) } else { presentedIDs.remove(id) }
                module.panelVisibilityDidChange(isVisible: visible)
                if pendingPresentation != nil { return }
            }
            if !page.contains(id), pageIDs.remove(id) != nil {
                (module as? any PageExitObserving)?.pageDidClose()
                if pendingPresentation != nil { return }
            }
        }
        // 保留完整的目标集合，方便原地启用的模块接回当前页面。
        presentedIDs = ids
        pageIDs = page
    }

    /// 退出时释放模块的订阅和任务，不修改持久化的开关。
    func shutdown() {
        present([])
        let active = enabledModules
        activationIDs.removeAll()
        enabledIDs = []
        for module in active {
            module.activationDidChange(isActive: false)
            didDisable?(module.id)
        }
    }

    private func refreshEnabledIDs() {
        let enabled = Set(modules.filter { module in
            guard !(module is any DeferredModule) else { return false }
            if pluginIDs.contains(module.id) { return shouldLoadPlugin(module.id) }
            return enabledOverrides[module.id] ?? module.isEnabledByDefault
        }.map(\.id))
        for id in enabled where activationIDs[id] == nil { activationIDs[id] = UUID() }
        enabledIDs = enabled
    }
}
