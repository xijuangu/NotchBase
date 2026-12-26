import SwiftUI

/// 一张展开态卡片和可选的紧凑指示。窗口、分页与卡片外观由宿主统一提供。
///
/// 使用稳定、非空且在宿主中唯一的标识。模块实例可跨页面、窗口和屏幕复用。
/// 宿主可能仅为设置预览请求视图。请在可见性回调中管理采样和订阅。
@MainActor
public protocol NotchModule: AnyObject, Identifiable where ID == String {
    var id: String { get }
    var title: String { get }
    /// SF Symbols 图标名称。
    var icon: String { get }
    var summary: String { get }
    /// 用户已有的显式选择优先。
    var isEnabledByDefault: Bool { get }

    func makeExpandedView() -> AnyView
    func makeCompactLeadingView() -> AnyView?
    func makeCompactTrailingView() -> AnyView?

    /// 注册时接收初始状态，随后跟随模块开关。
    func activationDidChange(isActive: Bool)
    /// 卡片或紧凑指示可见时启动工作，隐藏后暂停。
    func panelVisibilityDidChange(isVisible: Bool)
}

public extension NotchModule {
    var summary: String { "" }
    var isEnabledByDefault: Bool { true }
    func makeCompactLeadingView() -> AnyView? { nil }
    func makeCompactTrailingView() -> AnyView? { nil }
    func activationDidChange(isActive: Bool) {}
    func panelVisibilityDidChange(isVisible: Bool) {}
}

/// 设置可以在模块停用时打开。重置操作只影响此模块的偏好。
@MainActor
public protocol ConfigurableModule: NotchModule {
    func makeSettingsView() -> AnyView
    func restoreDefaults()
}

/// 接收用户实际放下的本机文件或文件夹。成功接收时返回 true。
@MainActor
public protocol FileDropReceiving: NotchModule {
    func receiveFiles(_ urls: [URL]) -> Bool
}

/// 接收用户实际放下的纯文本。拒绝时返回 false，不应产生副作用。
@MainActor
public protocol TextDropReceiving: NotchModule {
    func receiveText(_ text: String) -> Bool
}

/// 一个由用户主动触发的快捷操作。标识在所属模块内唯一。
public struct ModuleAction: Identifiable {
    public let id: String
    public let title: String
    public let icon: String
    public let action: @MainActor () -> Void

    public init(id: String, title: String, icon: String, action: @escaping @MainActor () -> Void) {
        self.id = id
        self.title = title
        self.icon = icon
        self.action = action
    }
}

/// 返回当前可执行的操作。宿主可以反复读取此属性，读取时不要执行操作。
@MainActor
public protocol ModuleActionProviding: NotchModule {
    var moduleActions: [ModuleAction] { get }
}

public extension ModuleActionProviding {
    /// 菜单和卡片按标识重新读取操作，重复标识保留首次出现的一项。
    var availableModuleActions: [ModuleAction] {
        var seen = Set<String>()
        return moduleActions.filter {
            !$0.id.isEmpty && !$0.title.isEmpty && seen.insert($0.id).inserted
        }
    }
}

/// 仅提供所属卡片已注册的快捷操作，按 ID 重新检查模块启用状态。
private struct CardActionKey: EnvironmentKey {
    static let defaultValue: @MainActor @Sendable (String) -> Bool = { _ in false }
}

public extension ModuleAction {
    /// 用 @Environment(ModuleAction.perform) 取得当前卡片的操作入口。
    /// 在按钮里调用 perform("edit")，在相应的 ModuleAction 中同步请求编辑器。
    static var perform: WritableKeyPath<EnvironmentValues, @MainActor @Sendable (String) -> Bool> {
        \.performModuleAction
    }
}

private extension EnvironmentValues {
    var performModuleAction: @MainActor @Sendable (String) -> Bool {
        get { self[CardActionKey.self] }
        set { self[CardActionKey.self] = newValue }
    }
}

/// 宿主为每个模块单独提供的展示入口。请求可能因模块停用或交互冲突而失败。
@MainActor
public protocol ModuleHost: AnyObject {
    /// 请求短暂展示模块所在的页面，不获取键盘焦点。
    @discardableResult func reveal(for duration: Duration) -> Bool

    /// 仅在用户触发的 ModuleAction 内同步调用。返回 false 时保留草稿并提示用户。
    @discardableResult func presentEditor(title: String, content: AnyView) -> Bool

    /// 关闭此模块的编辑窗口。
    func dismissEditor()
}

/// 从 2.9.0 开始，HostedModule 可以在可见卡片的按钮中请求自己的 ConfigurableModule 设置。
/// 引用此接口的独立包需声明 minimumHostVersion 2.9.0 或更高版本，沿用原有功能声明。
@MainActor
public protocol ModuleSettingsHost: ModuleHost {
    /// 停用、隐藏、缺少设置或与其他编辑操作冲突时返回 false。
    @discardableResult func requestSettings() -> Bool
}

/// 需要临时展示或独立编辑窗口的模块通过此回调获得宿主，建议使用弱引用。
@MainActor
public protocol HostedModule: NotchModule {
    func connect(to host: any ModuleHost)
}

/// 模块通过可选协议接入的功能。打包时把对应名称写入 module.json 的 capabilities。
public enum ModuleCapability: String, Codable, CaseIterable, Sendable {
    case actions, fileDrop, textDrop, compactNotices, moduleLayout

    @MainActor
    public static func provided(by module: any NotchModule) -> [Self] {
        var result = [Self]()
        if module is any ModuleActionProviding { result.append(.actions) }
        if module is any FileDropReceiving { result.append(.fileDrop) }
        if module is any TextDropReceiving { result.append(.textDrop) }
        if module is any CompactNoticeProviding { result.append(.compactNotices) }
        if module is any ModuleLayoutProviding { result.append(.moduleLayout) }
        return result
    }
}
