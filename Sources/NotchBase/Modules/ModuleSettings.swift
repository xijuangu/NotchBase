import SwiftUI

/// 有独立偏好的模块按需实现。设置可以在模块停用时打开，不会触发模块的可见性回调。
@MainActor
protocol ConfigurableModule: NotchModule {
    func makeSettingsView() -> AnyView
    func restoreDefaults()
}

/// 每个模块独占一个偏好键。只存配置，不存业务数据、开关、顺序或分页。
struct ModuleSettingsStore<Value: Codable & Equatable> {
    private let defaults: UserDefaults
    private let key: String
    let initial: Value

    init(_ moduleID: String, initial: Value, defaults: UserDefaults) {
        self.key = "modules.options." + moduleID
        self.initial = initial
        self.defaults = defaults
    }

    func load() -> Value {
        guard let data = defaults.data(forKey: key),
              let value = try? JSONDecoder().decode(Value.self, from: data) else { return initial }
        return value
    }

    func save(_ value: Value) {
        if value == initial {
            defaults.removeObject(forKey: key)
        } else if let data = try? JSONEncoder().encode(value) {
            defaults.set(data, forKey: key)
        }
    }
}
