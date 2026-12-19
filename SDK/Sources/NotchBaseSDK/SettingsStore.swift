import Foundation

/// 每个模块独占一个偏好键。只存配置，不存业务数据、开关、顺序或分页。
public struct ModuleSettingsStore<Value: Codable & Equatable> {
    private let defaults: UserDefaults
    private let key: String
    public let initial: Value

    public init(_ moduleID: String, initial: Value, defaults: UserDefaults) {
        self.key = "modules.options." + moduleID
        self.initial = initial
        self.defaults = defaults
    }

    public func load() -> Value {
        guard let data = defaults.data(forKey: key),
              let value = try? JSONDecoder().decode(Value.self, from: data) else { return initial }
        return value
    }

    public func save(_ value: Value) {
        if value == initial {
            defaults.removeObject(forKey: key)
        } else if let data = try? JSONEncoder().encode(value) {
            defaults.set(data, forKey: key)
        }
    }
}
