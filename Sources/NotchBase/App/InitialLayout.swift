import Foundation

/// 首次使用时为随附模块写入普通布局偏好。后续调整沿用用户的开关、排序和分页。
@MainActor
enum InitialLayout {
    static func prepare(in defaults: UserDefaults) {
        typealias Modules = ModuleRegistry.Key
        typealias Pages = PageLayout.Key
        let keys = [Modules.order, Modules.enabledOverrides, Modules.removed,
                    Pages.pageCount, Pages.assignments, Pages.rememberPage, Pages.lastPage]
        guard keys.allSatisfy({ defaults.object(forKey: $0) == nil }) else { return }

        let pages = [
            ["dev.notchbase.system-monitor", "dev.notchbase.file-shelf", "dev.notchbase.text-shelf"],
            ["dev.notchbase.focus-timer", "dev.notchbase.quick-access", ExtraModules.quotaID],
            ["dev.notchbase.calendar"]
        ]
        let order = pages.flatMap { $0 }
        var assignments: [String: Int] = [:]
        for (index, modules) in pages.enumerated() {
            for id in modules { assignments[id] = index }
        }
        defaults.set(order, forKey: Modules.order)
        defaults.set(Dictionary(uniqueKeysWithValues: order.map { ($0, true) }), forKey: Modules.enabledOverrides)
        defaults.set(pages.count, forKey: Pages.pageCount)
        defaults.set(assignments, forKey: Pages.assignments)
    }
}
