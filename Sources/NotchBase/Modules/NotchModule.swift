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

/// 页内滚动可以暂停刷新。结束页面时，再清理该页的短期反馈。
@MainActor
protocol PageExitObserving: NotchModule {
    func pageDidClose()
}

/// 宿主管理的纯数据卡片。
@MainActor
protocol ImportedModule: NotchModule {}

/// 只展示安装信息，直到用户启用时再加载模块代码。
@MainActor
protocol DeferredModule: NotchModule {
    var declaresCompactNotices: Bool { get }
}

extension DeferredModule {
    var declaresCompactNotices: Bool { false }
}

extension NotchModule {
    var supportsCompactNotices: Bool {
        self is any CompactNoticeProviding || (self as? any DeferredModule)?.declaresCompactNotices == true
    }
}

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
