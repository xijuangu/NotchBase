import Foundation

/// 鼠标移到刘海区域时的行为。
enum HoverMode: String, CaseIterable, Identifiable {
    /// 显示紧凑提示，点击后展开。
    case peek
    /// 直接展开。
    case expand
    /// 关闭悬停，通过菜单栏展开。
    case off

    var id: String { rawValue }

    var title: String {
        switch self {
        case .peek: "显示紧凑提示，点击展开"
        case .expand: "直接展开"
        case .off: "关闭悬停"
        }
    }
}

/// 固定屏幕按系统显示 UUID 持久化，避免依赖会随插拔变化的屏幕序号。
enum DisplayPreference: Hashable {
    case automatic
    case followPointer
    case fixed(UUID)

    init(stored: String?) {
        if stored == "pointer" { self = .followPointer }
        else if let stored, let id = UUID(uuidString: stored) { self = .fixed(id) }
        else { self = .automatic }
    }

    var stored: String? {
        switch self {
        case .automatic: nil
        case .followPointer: "pointer"
        case .fixed(let id): id.uuidString
        }
    }
}

/// 用户偏好，直接存在 UserDefaults 里。
@MainActor
final class AppSettings: ObservableObject {
    private enum Key {
        static let display = "settings.display"
        static let hideDelay = "settings.hideDelay"
        static let hoverDelay = "settings.hoverDelay"
        static let leading = "settings.leading"
        static let trailing = "settings.trailing"
        static let hoverMode = "settings.hoverMode"
        static let alwaysShowCompact = "settings.alwaysShowCompact"
        static let showStatusItem = "settings.showStatusItem"
    }

    static let hideDelays = [250, 500, 1000, 2000]
    static let hoverDelays = [0, 150, 300, 500]

    @Published var display: DisplayPreference {
        didSet { defaults.set(display.stored, forKey: Key.display) }
    }

    @Published var hideDelay: Int { didSet { defaults.set(hideDelay, forKey: Key.hideDelay) } }
    @Published var hoverDelay: Int { didSet { defaults.set(hoverDelay, forKey: Key.hoverDelay) } }

    /// nil 表示按模块顺序自动选取，空串表示使用默认提示，其余值是模块 ID。
    @Published var leading: String? { didSet { defaults.set(leading, forKey: Key.leading) } }
    @Published var trailing: String? { didSet { defaults.set(trailing, forKey: Key.trailing) } }

    @Published var alwaysShowCompact: Bool {
        didSet { defaults.set(alwaysShowCompact, forKey: Key.alwaysShowCompact) }
    }

    @Published var hoverMode: HoverMode {
        didSet {
            defaults.set(hoverMode.rawValue, forKey: Key.hoverMode)
            // 关闭悬停后保留菜单入口，方便手动展开面板。
            if hoverMode == .off, !showStatusItem { showStatusItem = true }
        }
    }

    @Published var showStatusItem: Bool {
        didSet { defaults.set(showStatusItem, forKey: Key.showStatusItem) }
    }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        display = DisplayPreference(stored: defaults.string(forKey: Key.display))
        let hide = defaults.integer(forKey: Key.hideDelay)
        let hover = defaults.integer(forKey: Key.hoverDelay)
        hideDelay = Self.hideDelays.contains(hide) ? hide : 500
        hoverDelay = Self.hoverDelays.contains(hover) ? hover : 0
        leading = defaults.string(forKey: Key.leading)
        trailing = defaults.string(forKey: Key.trailing)
        alwaysShowCompact = defaults.bool(forKey: Key.alwaysShowCompact)
        self.hoverMode = defaults.string(forKey: Key.hoverMode).flatMap(HoverMode.init(rawValue:)) ?? .peek
        let requested = defaults.object(forKey: Key.showStatusItem) as? Bool ?? true
        self.showStatusItem = requested || (defaults.string(forKey: Key.hoverMode) == HoverMode.off.rawValue)
    }
}
