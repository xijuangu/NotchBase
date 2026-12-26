import AppKit

extension FileTransfer {
    /// 可见页优先，其余按用户排序。一次投放只交给提示里明确展示的那个模块。
    @MainActor
    static func receiver(in registry: ModuleRegistry, layout: PageLayout) -> (any FileDropReceiving)? {
        preferred(in: registry, layout: layout) { $0 is any FileDropReceiving } as? any FileDropReceiving
    }

    @MainActor
    static func textReceiver(in registry: ModuleRegistry, layout: PageLayout) -> (any TextDropReceiving)? {
        preferred(in: registry, layout: layout) { $0 is any TextDropReceiving } as? any TextDropReceiving
    }

    @MainActor
    private static func preferred(in registry: ModuleRegistry, layout: PageLayout,
                                  matches: (any NotchModule) -> Bool) -> (any NotchModule)? {
        var first: (any NotchModule)?
        for module in registry.enabledModules where matches(module) {
            if layout.pageIndex(forModuleID: module.id) == layout.currentPage { return module }
            if first == nil { first = module }
        }
        return first
    }
}
