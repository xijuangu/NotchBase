/// 页面结束时释放短期反馈。卡片只因页内滚动移出视口时，宿主仅更新可见性。
/// 切页或收起面板时，即使模块仍展示紧凑指示，也会收到这个回调。
@MainActor
public protocol PageExitObserving: NotchModule {
    func pageDidClose()
}

/// 只在操作会丢失工作时返回简短说明，其他时候返回 nil。
/// 宿主负责确认，取消时保留当前会话。读取这些属性不应修改数据或打开对话框。
@MainActor
public protocol ModuleWithTemporaryWork: NotchModule {
    var disableWarning: String? { get }
    var quitWarning: String? { get }
    /// 用户通过窗口关闭按钮、⌘W 或 Esc 关闭编辑器时显示。主动调用 dismissEditor() 前请自行保存或确认放弃。
    var editorCloseWarning: String? { get }
    /// 更新或重新安装会替换实例。即使已停用，宿主也会向仍在内存中的实例查询。
    /// 返回说明可暂停替换。请告诉用户如何保存或清空临时内容，再重新导入。
    var replacementWarning: String? { get }
}

public extension ModuleWithTemporaryWork {
    var quitWarning: String? { nil }
    var editorCloseWarning: String? { nil }
    var replacementWarning: String? { nil }
}

/// 将重启需要的本机副本与偏好分开管理。宿主只向已经加载的实例请求清理。
@MainActor
public protocol ShelfRestoring: NotchModule {
    /// 用户恢复默认偏好前展示。重置仍由 ConfigurableModule.restoreDefaults() 执行。
    var resetDescription: String { get }
    /// 用户确认移除前说明哪些内容将被清理。
    var removalDescription: String { get }
    /// 确认移除后清理本模块保存的副本，保留用户原件和偏好。返回 false 时保留安装以便重试。
    /// 停用、更新和退出应用不会触发这个方法。
    @discardableResult func discardRestoredContent() -> Bool
}
