import Foundation

/// 2.10 起随附版和独立版使用相同的域名标识。只转换布局里的旧标识，
/// 个人模块、授权记录和各卡片自己的存储键保持原值。
struct ModuleIdentity {
    static let orderKey = "modules.order"
    private static let legacy: Set<String> = [
        "system-monitor", "file-shelf", "text-shelf", "focus-timer", "quick-access", "calendar"
    ]

    private let separate: Set<String>

    init(_ defaults: UserDefaults) {
        // 旧版导入后会保存完整顺序。两项并存时给随附版保留旧位置，让独立包沿用自己的默认值。
        let order = Set(defaults.stringArray(forKey: Self.orderKey) ?? [])
        separate = Self.legacy.filter { order.contains($0) && order.contains(Self.current($0)) }
    }

    static func current(_ id: String) -> String {
        legacy.contains(id) ? "dev.notchbase." + id : id
    }

    func layoutID(_ id: String) -> String {
        separate.contains(id) ? id : Self.current(id)
    }

    func currentValues<T>(_ stored: [String: T]) -> [String: T] {
        var result = stored
        for old in Self.legacy where !separate.contains(old) {
            let id = Self.current(old)
            if let value = result.removeValue(forKey: old), result[id] == nil {
                result[id] = value
            }
        }
        return result
    }
}
