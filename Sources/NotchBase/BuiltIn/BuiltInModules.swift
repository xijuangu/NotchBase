import Foundation

/// 基础模块与扩展使用同一个注册接口，用户可以独立关闭、配置或调整顺序。
@MainActor
enum BuiltInModules {
    static func register(in registry: ModuleRegistry, defaults: UserDefaults = .standard,
                         shelfDirectory: URL? = nil) {
        registry.bundle("system-monitor", "CPU 与内存") { SystemMonitorModule(defaults: defaults) }
        registry.bundle("file-shelf", "文件中转") {
            FileShelfModule(defaults: defaults, snapshot: ShelfSnapshot(.files, directory: shelfDirectory))
        }
    }
}
