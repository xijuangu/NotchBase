import Foundation

/// 在基础卡片和个人扩展之后注册。只加入可选列表，不调整已有页面和开关。
@MainActor
enum ExtraModules {
    static func register(in registry: ModuleRegistry, defaults: UserDefaults = .standard) {
        registry.register(TerminalModule(defaults: defaults))
        registry.register(QuickAccessModule(defaults: defaults))
        registry.register(TextShelfModule(defaults: defaults))
        registry.register(FocusTimerModule(defaults: defaults))
        registry.register(BatteryModule(defaults: defaults))
        registry.register(CalendarModule(defaults: defaults))
        registry.register(MusicModule(defaults: defaults))
    }
}
