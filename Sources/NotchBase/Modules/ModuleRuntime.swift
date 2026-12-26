import SwiftUI
#if canImport(NotchBaseSDK)
import NotchBaseSDK
#endif

/// 用户选择快捷操作或卡片设置时由宿主创建编辑器。常规面板始终保持非激活状态。
@MainActor
protocol ModuleEditorPresenting: AnyObject {
    var isEditing: Bool { get }
    func open(owner: String, title: String, content: AnyView) -> Bool
    func close(owner: String)
}

/// 每个模块只拿到绑定自己 ID 的入口。菜单快照不保留模块的动作闭包。
@MainActor
final class ModuleRuntime {
    typealias SettingsView = @MainActor (any ConfigurableModule, AnyView) -> AnyView

    struct ActionKey {
        let moduleID: String
        let actionID: String?
        var revision: UUID?
    }

    struct Entry {
        let key: ActionKey
        let title: String
        let icon: String
    }

    struct Group {
        let title: String
        let icon: String
        let entries: [Entry]
    }

    private class Host: ModuleSettingsHost {
        let id: String
        weak var owner: (any NotchModule)?
        weak var runtime: ModuleRuntime?

        init(_ owner: any NotchModule, runtime: ModuleRuntime) {
            id = owner.id
            self.owner = owner
            self.runtime = runtime
        }

        func reveal(for duration: Duration) -> Bool {
            runtime?.show(id, for: duration) ?? false
        }

        func requestSettings() -> Bool {
            guard let runtime, !runtime.openingSettings,
                  let module = owner as? any ConfigurableModule else { return false }
            func canOpen() -> Bool {
                runtime.hosts[id] === self && runtime.registry.isCardVisible(module) && !runtime.editor.isEditing
            }
            guard canOpen() else { return false }
            runtime.openingSettings = true
            defer { runtime.openingSettings = false }
            let content = runtime.settingsView(module, module.makeSettingsView())
            // 视图由模块提供。构建期间模块可能切走页面或结束本次启用。
            guard canOpen() else { return false }
            return runtime.editor.open(owner: id, title: module.title + "设置", content: content)
        }

        func presentEditor(title: String, content: AnyView) -> Bool {
            guard let runtime, runtime.actingID == id,
                  let module = runtime.active(id) else { return false }
            return runtime.editor.open(owner: id, title: module.title + " · " + title, content: content)
        }

        func dismissEditor() { runtime?.editor.close(owner: id) }
    }

    private final class NoticeHost: Host, CompactNoticeDelivery {
        func post(_ notice: CompactNotice) -> (any CompactNoticeTicket)? {
            post(notice, kind: notice.inferredKind)
        }

        func post(_ notice: CompactNotice, kind: NoticeKind) -> (any CompactNoticeTicket)? {
            guard let runtime, runtime.registry.activationIDs[id] != nil,
                  runtime.hosts[id] === self, runtime.allowsNotices(id) else { return nil }
            return runtime.notices.post(notice, source: id, kind: kind)
        }
    }

    private let registry: ModuleRegistry
    private let editor: any ModuleEditorPresenting
    private let notices: NoticeQueue
    private let allowsNotices: (String) -> Bool
    private let settingsView: SettingsView
    private var openingSettings = false
    private let reveal: (String, Duration, Bool) -> Bool
    private var hosts: [String: Host] = [:]
    private var revision = UUID()
    private var actingID: String?

    init(registry: ModuleRegistry, editor: any ModuleEditorPresenting,
         notices: NoticeQueue = NoticeQueue(), allowsNotices: @escaping (String) -> Bool = { _ in true },
         settingsView: @escaping SettingsView = { _, content in content },
         reveal: @escaping (String, Duration, Bool) -> Bool) {
        self.registry = registry
        self.editor = editor
        self.notices = notices
        self.allowsNotices = allowsNotices
        self.settingsView = settingsView
        self.reveal = reveal
        registry.didDisable = { [weak self] id in
            guard let self else { return }
            // A menu from the previous activation must stay invalid after a quick restart.
            revision = UUID()
            if let host = hosts[id], host is NoticeHost || host.owner is any ConfigurableModule {
                hosts.removeValue(forKey: id)?.runtime = nil
                if host is NoticeHost { self.notices.remove(source: id) }
            }
            self.editor.close(owner: id)
        }
    }

    func connect() {
        registry.willEnable = { [weak self] module in self?.connect(module) }
        registry.didChangeInstallation = { [weak self] in
            guard let self else { return }
            revision = UUID()
            for (id, host) in hosts where !registry.modules.contains(where: { $0 === host.owner }) {
                hosts.removeValue(forKey: id)?.runtime = nil
            }
            registry.modules.forEach { connect($0) }
        }
        registry.modules.forEach { connect($0) }
    }

    private func connect(_ candidate: any NotchModule) {
        guard let module = candidate as? any HostedModule, hosts[module.id] == nil else { return }
        // 通知和设置入口只对本次启用有效，重新启用时交付新入口。
        let supportsNotices = module is any CompactNoticeProviding
        if supportsNotices || module is any ConfigurableModule {
            guard registry.isEnabled(module) else { return }
        }
        let host = supportsNotices ? NoticeHost(module, runtime: self) : Host(module, runtime: self)
        hosts[module.id] = host
        module.connect(to: host)
    }

    private func active(_ id: String) -> (any NotchModule)? {
        registry.enabledIDs.contains(id) ? registry.modules.first { $0.id == id } : nil
    }

    private func show(_ id: String, for duration: Duration) -> Bool {
        guard duration > .zero, !editor.isEditing, active(id) != nil else { return false }
        return reveal(id, min(.seconds(10), max(.seconds(1), duration)), false)
    }

    private func actions(of module: any NotchModule) -> [ModuleAction] {
        (module as? any ModuleActionProviding)?.availableModuleActions ?? []
    }

    var groups: [Group] {
        registry.enabledModules.map { module in
            let reveal = Entry(key: .init(moduleID: module.id, actionID: nil, revision: revision),
                               title: "在面板中显示", icon: "rectangle.topthird.inset.filled")
            let custom = actions(of: module).map {
                Entry(key: .init(moduleID: module.id, actionID: $0.id, revision: revision), title: $0.title, icon: $0.icon)
            }
            return Group(title: module.title, icon: module.icon, entries: [reveal] + custom)
        }
    }

    /// 菜单展开后模块可能已停用。执行时重新按稳定标识查找，并将焦点权限限定在这次同步调用内。
    @discardableResult
    func perform(_ key: ActionKey) -> Bool {
        guard actingID == nil, key.revision == nil || key.revision == revision, let module = active(key.moduleID) else { return false }
        guard let actionID = key.actionID else { return reveal(key.moduleID, .seconds(4), true) }
        guard let action = actions(of: module).first(where: { $0.id == actionID }) else { return false }
        actingID = key.moduleID
        defer { actingID = nil }
        action.action()
        return true
    }
}
