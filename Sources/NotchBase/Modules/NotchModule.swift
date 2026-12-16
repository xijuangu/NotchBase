import SwiftUI

/// 刘海模块：一块展开态内容，加上可选的紧凑态（刘海两侧）指示内容。
///
/// 约定：
/// - 所有方法都在主线程调用；
/// - 展开态内容要自带明确尺寸，高度建议不超过 200pt；
/// - 后台工作（轮询、监听等）只在模块可见时进行：在 `panelVisibilityDidChange` 里启动和暂停，
///   模块被禁用时在 `activationDidChange` 里收尾。面板隐藏时停止持续采样和订阅。
@MainActor
protocol NotchModule: AnyObject, Identifiable {
    /// 唯一标识，用于持久化启用状态。
    var id: String { get }
    /// 显示在设置和卡片标题里的名称。
    var title: String { get }
    /// SF Symbol 名称。
    var icon: String { get }
    var summary: String { get }
    /// 用户没有显式设置过时的启用状态。
    var isEnabledByDefault: Bool { get }

    func makeExpandedView() -> AnyView
    func makeCompactLeadingView() -> AnyView?
    func makeCompactTrailingView() -> AnyView?

    /// 模块被启用或禁用。
    func activationDidChange(isActive: Bool)
    /// 模块在面板中变得可见或不可见，包含翻页与调整紧凑指示。
    func panelVisibilityDidChange(isVisible: Bool)
}

extension NotchModule {
    var summary: String { "" }
    var isEnabledByDefault: Bool { true }
    func makeCompactLeadingView() -> AnyView? { nil }
    func makeCompactTrailingView() -> AnyView? { nil }
    func activationDidChange(isActive: Bool) {}
    func panelVisibilityDidChange(isVisible: Bool) {}
}
