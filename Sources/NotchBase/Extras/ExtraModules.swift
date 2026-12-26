import Foundation

/// 在第三方源码之前登记随附模块，避免同名 ID 顶替已移除的模块。
@MainActor
enum ExtraModules {
    static let quotaID = "dev.notchbase.ai-quota"

    static func register(in registry: ModuleRegistry, defaults: UserDefaults = .standard,
                         shelfDirectory: URL? = nil, installedPackages: Set<String> = []) {
        registry.bundle("dev.notchbase.quick-access", "常用入口", installedPackages: installedPackages) {
            QuickAccessModule(defaults: defaults)
        }
        registry.bundle("dev.notchbase.text-shelf", "文字暂存", installedPackages: installedPackages) {
            TextShelfModule(defaults: defaults, snapshot: ShelfSnapshot("text", directory: shelfDirectory))
        }
        registry.bundle("dev.notchbase.focus-timer", "专注计时", installedPackages: installedPackages) {
            FocusTimerModule(defaults: defaults)
        }
        registry.bundle("dev.notchbase.calendar", "日历日程", installedPackages: installedPackages) {
            CalendarModule(defaults: defaults)
        }
        registry.bundle(quotaID, "AI 额度", installedPackages: installedPackages) {
            AIQuotaModule(defaults: defaults, enabledByDefault: false)
        }
    }
}
