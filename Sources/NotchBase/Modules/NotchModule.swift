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
public typealias PageExitObserving = NotchBaseSDK.PageExitObserving
public typealias ModuleWithTemporaryWork = NotchBaseSDK.ModuleWithTemporaryWork
public typealias ShelfRestoring = NotchBaseSDK.ShelfRestoring
public typealias ShelfSnapshot = NotchBaseSDK.ShelfSnapshot
public typealias FileDragHandle = NotchBaseSDK.FileDragHandle
public typealias FileDragSourceView = NotchBaseSDK.FileDragSourceView
#endif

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

// 兼容随附版使用的两个旧文件名。
extension ShelfSnapshot {
    enum Kind: String { case files, text }

    init(_ kind: Kind, directory: URL? = nil) {
        self.init(kind.rawValue, directory: directory)
    }
}
