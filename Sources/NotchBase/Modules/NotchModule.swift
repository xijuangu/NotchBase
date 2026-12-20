import AppKit

// 应用链接独立 SDK。单目标测试直接编译相同的 SDK 源码。
#if canImport(NotchBaseSDK)
import NotchBaseSDK

public typealias NotchModule = NotchBaseSDK.NotchModule
public typealias FileDropReceiving = NotchBaseSDK.FileDropReceiving
public typealias TextDropReceiving = NotchBaseSDK.TextDropReceiving
public typealias ModuleAction = NotchBaseSDK.ModuleAction
public typealias ModuleActionProviding = NotchBaseSDK.ModuleActionProviding
public typealias ModuleHost = NotchBaseSDK.ModuleHost
public typealias HostedModule = NotchBaseSDK.HostedModule
#endif

/// 仅由宿主在运行时装入的纯数据卡片。编入应用的 Swift 模块走原来的注册路径。
@MainActor
protocol ImportedModule: NotchModule {}

@MainActor
protocol ModuleWithTemporaryWork: NotchModule {
    /// 只有停用会丢失当前工作时才提示。
    var disableWarning: String? { get }
    var quitWarning: String? { get }
    var editorCloseWarning: String? { get }
}

extension ModuleWithTemporaryWork {
    var quitWarning: String? { nil }
    var editorCloseWarning: String? { nil }
}

/// 工作区自行绘制完整窗口内容。只有用户主动打开的编辑窗口会分发按键。
@MainActor
protocol WorkspaceModule: NotchModule {
    var workspaceMinimumSize: NSSize { get }
    var workspaceInitialSize: NSSize { get }
    /// 在用户主动打开工作区时读取。已显示的窗口不会跟随偏好移动。
    var workspaceDropsFromTop: Bool { get }
    func handleWorkspaceKey(_ event: NSEvent) -> Bool
    func workspaceDidClose()
}

extension WorkspaceModule {
    var workspaceDropsFromTop: Bool { false }
}
