/// 2.10 起随附版和独立版使用相同的域名标识。旧值只在读取布局偏好时转换，
/// 个人模块、授权记录和各卡片自己的存储键保持原值。
enum ModuleIdentity {
    private static let legacy: Set<String> = [
        "system-monitor", "file-shelf", "text-shelf", "focus-timer", "quick-access", "calendar"
    ]

    static func current(_ id: String) -> String {
        legacy.contains(id) ? "dev.notchbase." + id : id
    }

    static func currentValues<T>(_ stored: [String: T]) -> [String: T] {
        var result = stored
        for old in legacy {
            if let value = result.removeValue(forKey: old), result[current(old)] == nil {
                result[current(old)] = value
            }
        }
        return result
    }
}
