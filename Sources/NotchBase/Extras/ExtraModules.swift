import Foundation

/// 在第三方源码之前登记随附模块，避免同名 ID 顶替已移除的模块。
@MainActor
enum ExtraModules {
    static func register(in registry: ModuleRegistry, defaults: UserDefaults = .standard) {
        registry.bundle("project-terminal", "项目终端") { TerminalModule(defaults: defaults) }
        registry.bundle("quick-access", "常用入口") { QuickAccessModule(defaults: defaults) }
        registry.bundle("text-shelf", "文字暂存") { TextShelfModule(defaults: defaults) }
        registry.bundle("focus-timer", "专注计时") { FocusTimerModule(defaults: defaults) }
        registry.bundle("battery", "电池状态") { BatteryModule(defaults: defaults) }
        registry.bundle("calendar", "日历日程") { CalendarModule(defaults: defaults) }
        registry.bundle("music", "音乐控制") { MusicModule(defaults: defaults) }
    }
}
