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

/// 暂存模块提供重置和移除时的提示，移除时清理对应列表。
@MainActor
protocol ShelfRestoring: NotchModule {
    var resetDescription: String { get }
    var removalDescription: String { get }
    @discardableResult func discardRestoredContent() -> Bool
}
