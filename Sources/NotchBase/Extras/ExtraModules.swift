import Foundation

/// 在第三方源码之前登记随附模块，避免同名 ID 顶替已移除的模块。
@MainActor
enum ExtraModules {
    static let quotaID = "dev.notchbase.ai-quota"

    static func register(in registry: ModuleRegistry, defaults: UserDefaults = .standard,
                         shelfDirectory: URL? = nil, quotaPackageInstalled: Bool = false) {
        registry.bundle("quick-access", "常用入口") { QuickAccessModule(defaults: defaults) }
        registry.bundle("text-shelf", "文字暂存") {
            TextShelfModule(defaults: defaults, snapshot: ShelfSnapshot(.text, directory: shelfDirectory))
        }
        registry.bundle("focus-timer", "专注计时") { FocusTimerModule(defaults: defaults) }
        registry.bundle("calendar", "日历日程") { CalendarModule(defaults: defaults) }
        registry.bundle(quotaID, "AI 额度", package: quotaPackageInstalled ? .installed : .available) {
            AIQuotaModule(defaults: defaults, enabledByDefault: false)
        }
    }
}
