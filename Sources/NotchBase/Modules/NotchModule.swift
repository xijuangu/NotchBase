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

@MainActor
protocol ModuleWithTemporaryWork: NotchModule {
    /// 只有停用会丢失当前工作时才提示。
    var disableWarning: String? { get }
    var quitWarning: String? { get }
}

extension ModuleWithTemporaryWork {
    var quitWarning: String? { nil }
}
