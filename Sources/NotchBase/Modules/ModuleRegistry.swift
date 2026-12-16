import Foundation

/// 已注册模块的集合，以及它们的启用状态。
@MainActor
final class ModuleRegistry: ObservableObject {
    private enum Key {
        static let order = "modules.order"
        static let enabledOverrides = "modules.enabledOverrides"
    }

    /// 已注册模块按用户顺序排列，未排序的模块沿用注册顺序。
    @Published private(set) var modules: [any NotchModule] = []
    /// 已启用模块的 id。
    @Published private(set) var enabledIDs: Set<String> = []

    private var order: [String]
    private var presentedIDs: Set<String> = []
    private var enabledOverrides: [String: Bool]
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.order = defaults.stringArray(forKey: Key.order) ?? []
        self.enabledOverrides = defaults.dictionary(forKey: Key.enabledOverrides) as? [String: Bool] ?? [:]
    }

    /// 已启用的模块，按用户顺序排列。
    var enabledModules: [any NotchModule] {
        modules.filter { enabledIDs.contains($0.id) }
    }

    func register(_ module: any NotchModule) {
        guard !modules.contains(where: { $0.id == module.id }) else {
            assertionFailure("模块 id 重复：\(module.id)")
            return
        }
        if let rank = order.firstIndex(of: module.id) {
            let i = modules.firstIndex { (order.firstIndex(of: $0.id) ?? Int.max) > rank }
            modules.insert(module, at: i ?? modules.count)
        } else {
            modules.append(module)
        }
        refreshEnabledIDs()
        updateActivation(of: module)
    }

    func isEnabled(_ module: any NotchModule) -> Bool {
        enabledOverrides[module.id] ?? module.isEnabledByDefault
    }

    func setEnabled(_ enabled: Bool, for module: any NotchModule) {
        guard isEnabled(module) != enabled else { return }
        if !enabled && presentedIDs.contains(module.id) {
            module.panelVisibilityDidChange(isVisible: false)
        }
        enabledOverrides[module.id] = enabled
        defaults.set(enabledOverrides, forKey: Key.enabledOverrides)
        refreshEnabledIDs()
        updateActivation(of: module)
    }

    private func updateActivation(of module: any NotchModule) {
        let enabled = isEnabled(module)
        module.activationDidChange(isActive: enabled)
        // 面板已经打开时启用模块，不必等到下次展开才开始更新。
        if enabled && presentedIDs.contains(module.id) { module.panelVisibilityDidChange(isVisible: true) }
    }

    /// 同一份顺序用于设置、展开态和自动选择的紧凑指示。新模块默认排在已排序模块后面。
    func move(_ module: any NotchModule, by delta: Int) {
        guard let i = modules.firstIndex(where: { $0.id == module.id }),
              delta == 1 || delta == -1, modules.indices.contains(i + delta) else { return }
        modules.swapAt(i, i + delta)
        order = modules.map(\.id)
        defaults.set(order, forKey: Key.order)
    }

    /// 只有实际出现在当前页或紧凑指示中的模块需要工作。两种形态共用的模块保持运行。
    func present(_ ids: Set<String>) {
        let changed = presentedIDs.symmetricDifference(ids)
        presentedIDs = ids
        for module in enabledModules where changed.contains(module.id) {
            module.panelVisibilityDidChange(isVisible: ids.contains(module.id))
        }
    }

    private func refreshEnabledIDs() {
        enabledIDs = Set(modules.filter(isEnabled).map(\.id))
    }
}
