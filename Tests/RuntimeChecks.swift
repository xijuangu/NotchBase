import SwiftUI

@MainActor
private final class EditorSpy: ModuleEditorPresenting {
    var owner: String?
    var title = ""
    var isEditing: Bool { owner != nil }
    var opens = 0
    func open(owner: String, title: String, content: AnyView) -> Bool {
        guard self.owner == nil || self.owner == owner else { return false }
        self.owner = owner
        self.title = title
        opens += 1
        return true
    }
    func close(owner: String) {
        if self.owner == owner { self.owner = nil }
    }
}

@MainActor
private class Card: HostedModule, ModuleActionProviding, TextDropReceiving {
    let id: String
    var title: String { id }
    let icon = "doc"
    weak var host: (any ModuleHost)?
    var connected = 0
    var canEdit = true
    var activity: [String] = []
    var onShow: (() -> Void)?
    init(_ id: String) { self.id = id }
    func connect(to host: any ModuleHost) { connected += 1; self.host = host }
    func makeExpandedView() -> AnyView { AnyView(EmptyView()) }
    func receiveText(_ text: String) -> Bool { true }
    func activationDidChange(isActive: Bool) { activity.append(isActive ? "activate" : "deactivate") }
    func panelVisibilityDidChange(isVisible: Bool) {
        activity.append(isVisible ? "show" : "hide")
        if isVisible { onShow?() }
    }
    var moduleActions: [ModuleAction] {
        guard canEdit else { return [] }
        let action = ModuleAction(id: "edit", title: "编辑", icon: "pencil") { [weak self] in
            self?.host?.presentEditor(title: "编辑", content: AnyView(EmptyView()))
        }
        return [action, action]
    }
}

private final class NoticeCard: Card, CompactNoticeProviding {}

@MainActor
private class SettingsCard: HostedModule, ConfigurableModule {
    let id = "org.example.options"
    let title = "偏好示例"
    let icon = "gear"
    weak var host: (any ModuleHost)?
    var preparingSettings: (() -> Void)?
    func connect(to host: any ModuleHost) { self.host = host }
    func makeExpandedView() -> AnyView { AnyView(EmptyView()) }
    func makeSettingsView() -> AnyView {
        let callback = preparingSettings
        preparingSettings = nil
        callback?()
        return AnyView(Text("显示详情"))
    }
    func restoreDefaults() {}
}

@main
struct RuntimeChecks {
    @MainActor
    private static func checkSettings(defaults: UserDefaults) {
        let registry = ModuleRegistry(defaults: defaults)
        let editor = EditorSpy()
        let runtime = ModuleRuntime(registry: registry, editor: editor) { _, _, _ in
            fatalError("打开设置不能切换面板")
        }
        runtime.connect()
        defer { withExtendedLifetime(runtime) {} }
        let module = SettingsCard()
        registry.register(module)
        precondition(ModuleCapability.provided(by: module).isEmpty)
        let settings = module.host as! any ModuleSettingsHost
        precondition(!settings.requestSettings(), "卡片尚未显示")
        registry.present([module.id])
        precondition(!settings.requestSettings(), "仅显示紧凑指示")
        registry.present([], page: [module.id])
        precondition(!settings.requestSettings(), "页内卡片已滚出视野")
        let plain = Card("plain")
        registry.register(plain)
        registry.present([module.id, plain.id], page: [module.id, plain.id])
        precondition((plain.host as? any ModuleSettingsHost)?.requestSettings() != true)
        module.preparingSettings = { precondition(!settings.requestSettings(), "构建设置时不能重入") }
        precondition(settings.requestSettings())
        precondition(editor.owner == module.id && editor.title == "偏好示例设置")
        precondition(!settings.requestSettings() && editor.opens == 1, "避免重复打开设置")
        registry.present([])
        precondition(editor.isEditing, "面板收起后保留设置窗口")
        registry.setEnabled(false, for: module)
        precondition(!editor.isEditing && !settings.requestSettings())
        registry.setEnabled(true, for: module)
        registry.present([module.id], page: [module.id])
        precondition(!settings.requestSettings(), "上次启用的设置入口已经失效")
        let current = module.host as! any ModuleSettingsHost
        precondition(current.requestSettings())
        settings.dismissEditor()
        precondition(editor.isEditing, "旧入口不能关闭新窗口")
        current.dismissEditor()
        precondition(!editor.isEditing)
        module.preparingSettings = { registry.present([]) }
        precondition(!current.requestSettings() && !editor.isEditing, "设置准备期间已离开卡片")
        registry.present([module.id], page: [module.id])
        precondition(current.requestSettings())
        registry.shutdown()
        precondition(!editor.isEditing && !current.requestSettings())
        print("模块设置入口通过 · 当前卡片、紧凑指示、滚动、停用与重新启用")
    }

    @MainActor
    private static func checkUpgrade(defaults: UserDefaults) {
        let monitor = "dev.notchbase.system-monitor"
        let timer = "dev.notchbase.focus-timer"
        let personal = "org.example.keep"
        defaults.set(["focus-timer", personal, "system-monitor", "calendar"], forKey: "modules.order")
        defaults.set(["focus-timer": true, "system-monitor": false], forKey: "modules.enabledOverrides")
        defaults.set(["calendar", "retired"], forKey: "modules.removed")
        defaults.set(4, forKey: "pages.count")
        defaults.set(["system-monitor": 3, "focus-timer": 2, personal: 1], forKey: "pages.assignments")
        defaults.set("focus-timer", forKey: "settings.leading")
        defaults.set(personal, forKey: "settings.trailing")
        defaults.set(["focus-timer", personal], forKey: "settings.mutedNotices")

        func start() -> ModuleRegistry {
            let modules = ModuleRegistry(defaults: defaults)
            for id in [monitor, timer, "dev.notchbase.calendar"] {
                modules.bundle(id, id, package: .available) { Card(id) }
            }
            precondition(modules.registerPlugin(Card(personal)))
            return modules
        }
        let registry = start()
        let layout = PageLayout(defaults: defaults)
        let settings = AppSettings(defaults: defaults)
        precondition(registry.modules.map(\.id) == [timer, personal, monitor] && registry.enabledIDs == [timer, personal],
                     "旧开关、顺序或已移除状态改变")
        precondition(registry.removedBundles.map(\.id) == ["dev.notchbase.calendar"])
        precondition(layout.pageIndex(forModuleID: monitor) == 3 && layout.pageIndex(forModuleID: timer) == 2)
        precondition(layout.pageIndex(forModuleID: personal) == 1 && layout.pageCount == 4)
        precondition(settings.leading == timer && settings.trailing == personal)
        precondition(!settings.allowsNotices(from: timer) && !settings.allowsNotices(from: personal))
        precondition(defaults.stringArray(forKey: "modules.order")?.first == "focus-timer",
                     "只需读取旧版布局，用户调整后再保存")
        registry.move(registry.modules[2], by: -1)
        layout.setPageIndex(0, forModuleID: timer)
        settings.setNotices(true, for: timer)
        registry.shutdown()
        let next = start()
        precondition(next.modules.map(\.id) == [timer, monitor, personal] && next.enabledIDs == [timer, personal])
        precondition(PageLayout(defaults: defaults).pageIndex(forModuleID: timer) == 0)
        precondition(AppSettings(defaults: defaults).allowsNotices(from: timer))
        next.shutdown()
        print("升级布局通过 · 老分页、顺序、已移除、紧凑指示、静音和独立扩展")
    }

    @MainActor
    private static func restoredLayout(_ defaults: UserDefaults) -> (ModuleRegistry, PageLayout, AppSettings) {
        let registry = ModuleRegistry(defaults: defaults)
        let layout = PageLayout(defaults: defaults)
        let settings = AppSettings(defaults: defaults)
        registry.didReleaseLegacySlot = { old, id in
            layout.restoreSlot(old, as: id)
            settings.restoreSlot(old, as: id)
        }
        return (registry, layout, settings)
    }

    @MainActor
    private static func checkExistingPackage(defaults: UserDefaults) {
        let old = "focus-timer", full = "dev.notchbase.focus-timer", other = "org.example.keep"
        defaults.set([old, other, full], forKey: "modules.order")
        defaults.set([old: false], forKey: "modules.enabledOverrides")
        defaults.set([old: 2], forKey: "pages.assignments")
        defaults.set(3, forKey: "pages.count")
        defaults.set([old], forKey: "settings.mutedNotices")
        defaults.set(full, forKey: "settings.trailing")
        for pass in 0..<2 {
            let (registry, layout, settings) = restoredLayout(defaults)
            registry.bundle(full, full, package: .installed) { Card(full) }
            let package = Card(full)
            precondition(registry.shouldLoadPlugin(full), "随附模块的停用值覆盖了独立安装的隐式启用")
            precondition(registry.registerPlugin(package) && registry.registerPlugin(Card(other)))
            precondition(registry.modules.map(\.id) == [other, full])
            precondition(settings.allowsNotices(from: full) && settings.trailing == full)
            if pass == 0 {
                precondition(layout.pageIndex(forModuleID: full) == 0)
                layout.setPageIndex(1, forModuleID: full)
                registry.saveOrder()
            } else {
                precondition(layout.pageIndex(forModuleID: full) == 1)
                precondition(registry.detach(package) && registry.restore(full))
                precondition(registry.modules.map(\.id) == [full, other], "切回随附版后应回到原来的位置")
                precondition(layout.pageIndex(forModuleID: full) == 2 && !settings.allowsNotices(from: full))
                precondition(settings.trailing == nil)
                precondition(PageLayout(defaults: defaults).pageIndex(forModuleID: full) == 2)
                precondition(!AppSettings(defaults: defaults).allowsNotices(from: full))
            }
            registry.shutdown()
        }
        print("同标识升级通过 · 独立包隐式启用、位置、紧凑指示和静音")
    }

    @MainActor
    private static func checkMissingPackage(defaults: UserDefaults) {
        let old = "system-monitor", full = "dev.notchbase.system-monitor", other = "org.example.keep"
        defaults.set([full, other, old], forKey: "modules.order")
        defaults.set([old: false], forKey: "modules.enabledOverrides")
        defaults.set([old: 2, full: 1], forKey: "pages.assignments")
        defaults.set(3, forKey: "pages.count")
        defaults.set([old], forKey: "settings.mutedNotices")
        defaults.set(old, forKey: "settings.leading")
        defaults.set(full, forKey: "settings.trailing")
        for _ in 0..<2 {
            let (registry, layout, settings) = restoredLayout(defaults)
            registry.bundle(full, full, installedPackages: []) { Card(full) }
            precondition(registry.registerPlugin(Card(other)))
            precondition(!registry.enabledIDs.contains(full), "缺失的独立包不能重新启用旧版已停用的随附模块")
            precondition(registry.modules.map(\.id) == [other, full])
            precondition(layout.pageIndex(forModuleID: full) == 2)
            precondition(settings.leading == full && settings.trailing == nil && !settings.allowsNotices(from: full))
            registry.shutdown()
        }
        print("同标识但未安装通过 · 两次启动保留随附版的停用、排序、页码、指示和静音")
    }

    @MainActor
    static func main() {
        let suite = "dev.notchbase.runtime." + UUID().uuidString
        let store = UserDefaults(suiteName: suite)!
        defer { store.removePersistentDomain(forName: suite) }
        checkExistingPackage(defaults: store)
        store.removePersistentDomain(forName: suite)
        checkMissingPackage(defaults: store)
        store.removePersistentDomain(forName: suite)
        checkUpgrade(defaults: store)
        store.removePersistentDomain(forName: suite)
        checkSettings(defaults: store)
        // 旧版和个性化构建可以交替使用。排序时不能抹掉暂时不可见的扩展。
        store.set(["a", "local-card", "b", "b"], forKey: "modules.order")
        store.set(["local-card": false], forKey: "modules.enabledOverrides")
        store.set(["b": 1, "local-card": 1], forKey: "pages.assignments")
        store.set(2, forKey: "pages.count")
        store.set(true, forKey: "pages.remember")
        store.set(1, forKey: "pages.last")
        store.set("local-card", forKey: "settings.trailing")
        let preferences = AppSettings(defaults: store)
        precondition(preferences.display == .automatic && preferences.trailing == "local-card")
        precondition(preferences.compactNotices && preferences.allowsNotices(from: "a"))
        precondition(!preferences.noticeSound)
        preferences.noticeSound = true
        precondition(AppSettings(defaults: store).noticeSound)
        preferences.setNotices(false, for: "a")
        preferences.compactNotices = false
        let restarted = AppSettings(defaults: store)
        precondition(!restarted.compactNotices && !restarted.allowsNotices(from: "a"))
        restarted.compactNotices = true
        precondition(!restarted.allowsNotices(from: "a") && restarted.allowsNotices(from: "b"))
        precondition(!restarted.alwaysShowCompact && restarted.trailing == "local-card")
        restarted.setNotices(true, for: "a")
        precondition(AppSettings(defaults: store).allowsNotices(from: "a"))
        let layout = PageLayout(defaults: store)
        layout.beginPresentation()
        let reg = ModuleRegistry(defaults: store)
        let a = Card("a"), b = Card("b")
        reg.register(a)
        reg.register(b)
        let duplicate = Card("a")
        precondition(!reg.register(duplicate) && !reg.register(Card(" ")))
        reg.setEnabled(false, for: duplicate)
        precondition(reg.enabledModules.count == 2)
        precondition(FileTransfer.textReceiver(in: reg, layout: layout) === b)
        precondition(FileTransfer.receiver(in: reg, layout: layout) == nil)
        layout.reveal(a.id)
        precondition(layout.currentPage == 0 && store.integer(forKey: "pages.last") == 1)
        layout.beginPresentation()
        precondition(layout.currentPage == 1)
        reg.move(b, by: -1)
        let restored = ModuleRegistry(defaults: store)
        for id in ["local-card", "a", "b"] { restored.register(Card(id)) }
        precondition(restored.modules.map(\.id) == ["b", "local-card", "a"])
        precondition(restored.enabledModules.map(\.id) == ["b", "a"])
        precondition(PageLayout(defaults: store).pageIndex(forModuleID: "local-card") == 1)

        let editor = EditorSpy()
        let notices = NoticeQueue()
        let build = NoticeCard("build")
        let sources = ModuleRegistry(defaults: store)
        let legacy = Card("legacy")
        sources.register(build)
        sources.register(legacy)
        let messages = ModuleRuntime(registry: sources, editor: editor, notices: notices,
                                     allowsNotices: { restarted.compactNotices && restarted.allowsNotices(from: $0) }) {
            _, _, _ in fatalError("紧凑通知不应请求展开面板")
        }
        messages.connect()
        defer { withExtendedLifetime(messages) {} }
        let message = CompactNotice(right: .init(text: "构建完成"))
        precondition(!(legacy.host is any CompactNoticeHost))
        let sender = build.host as! any CompactNoticeHost
        let delivery = build.host as! any CompactNoticeDelivery
        let stage = delivery.post(.init(left: .init(text: "正在校验")), kind: .progress)!
        precondition(notices.current?.id == stage.id && notices.recent.isEmpty)
        precondition(stage.cancel())
        let result = delivery.post(.init(right: .init(value: "100%", progress: 1)), kind: .result)!
        precondition(notices.recent.first?.id == result.id && notices.unreadCount == 1)
        precondition(result.cancel() && notices.recent.isEmpty)
        let firstNotice = sender.post(message)!
        precondition(notices.current?.id == firstNotice.id && notices.current?.source == build.id)
        precondition(notices.current?.notice == message && firstNotice.cancel() && notices.current == nil)
        restarted.setNotices(false, for: build.id)
        precondition(sender.post(message) == nil && notices.current == nil)
        restarted.setNotices(true, for: build.id)
        let next = NoticeCard("sync")
        sources.register(next)
        let old = sender.post(message)!
        let second = (next.host as! any CompactNoticeHost).post(message)!
        let waiting = sender.post(message)!
        sources.setEnabled(false, for: build)
        guard notices.current?.id == second.id, !old.cancel(), !waiting.cancel() else {
            print("停用时应撤回本次启用的全部通知，保留其他来源")
            exit(1)
        }
        sources.setEnabled(true, for: build)
        precondition(sender.post(message) == nil && second.cancel() && notices.current == nil)
        precondition((build.host as! any CompactNoticeHost).post(message) != nil)
        sources.shutdown()
        precondition(notices.current == nil)
        var duration = Duration.zero
        var explicit = false
        let runtime = ModuleRuntime(registry: reg, editor: editor) { _, delay, userSelected in
            duration = delay
            explicit = userSelected
            return true
        }
        runtime.connect()
        runtime.connect()
        precondition(a.connected == 1 && b.connected == 1)
        precondition(a.host?.reveal(for: .zero) == false)
        precondition(a.host?.reveal(for: .seconds(80)) == true && duration == .seconds(10) && !explicit)
        precondition(a.host?.reveal(for: .milliseconds(10)) == true && duration == .seconds(1))
        precondition(a.host?.presentEditor(title: "拒绝自动聚焦", content: AnyView(EmptyView())) == false)
        let group = runtime.groups[1]
        precondition(group.title == "a" && group.entries.count == 2)
        precondition(runtime.perform(group.entries[0].key) && explicit)
        let edit = group.entries[1].key
        a.canEdit = false
        precondition(!runtime.perform(edit))
        a.canEdit = true
        precondition(runtime.perform(edit) && editor.owner == a.id && editor.opens == 1)
        guard b.host?.reveal(for: .seconds(4)) == false else {
            print("编辑期间应拒绝其他模块的自动展示请求")
            exit(1)
        }
        b.host?.dismissEditor()
        precondition(editor.owner == a.id)
        reg.present(["a", "b"])
        reg.setEnabled(false, for: a)
        precondition(editor.owner == nil && !runtime.perform(edit))
        precondition(a.host?.reveal(for: .seconds(1)) == false && runtime.groups.count == 1)
        reg.shutdown()
        precondition(a.activity == ["activate", "show", "hide", "deactivate"])
        precondition(b.activity == a.activity && runtime.groups.isEmpty)
        precondition((store.dictionary(forKey: "modules.enabledOverrides") as? [String: Bool]) ==
                     ["local-card": false, "a": false])
        // 唤醒后计时到期可能立即切到计时页，后面的模块只应收到最终页面的可见性。
        for (initial, requested, landing, expected) in [
            (false, true, false, ["activate"]),
            (true, false, true, ["activate", "show"]),
            (true, true, false, ["activate", "show", "hide"])
        ] {
            let cards = ModuleRegistry(defaults: store)
            let timer = Card("alarm"), status = Card("status")
            cards.register(timer)
            cards.register(status)
            let display = ModuleRuntime(registry: cards, editor: editor) { _, _, _ in
                cards.present(landing ? ["alarm", "status"] : ["alarm"], page: ["alarm"])
                return true
            }
            display.connect()
            defer { withExtendedLifetime(display) {} }
            timer.onShow = { [weak timer] in precondition(timer?.host?.reveal(for: .seconds(1)) == true) }
            if initial { cards.present(["status"]) }
            cards.present(requested ? ["alarm", "status"] : ["alarm"])
            precondition(status.activity == expected, "页面切换后仍派发了旧可见状态")
            cards.present([])
            precondition(status.activity == (landing ? expected + ["hide"] : expected))
        }
        // 内置模块被移除后，旧宿主、编辑会话、菜单和投放目标都必须失效。
        let modules = ModuleRegistry(defaults: store)
        var instances = 0
        func add(_ target: ModuleRegistry) {
            target.bundle("text", "text") { instances += 1; return Card("text") }
        }
        add(modules)
        let tools = ModuleRuntime(registry: modules, editor: editor) { _, _, _ in true }
        tools.connect()
        let first = modules.modules[0] as! Card
        let previousHost = first.host!
        let staleAction = tools.groups[0].entries[1].key
        modules.setEnabled(false, for: first)
        modules.setEnabled(true, for: first)
        precondition(!tools.perform(staleAction) && editor.owner == nil, "请从重新启用后的菜单选择操作")
        let snapshot = tools.groups[0].entries[1].key
        modules.present(["text"])
        precondition(tools.perform(snapshot) && editor.owner == "text")
        precondition(modules.remove(first) && !modules.remove(first))
        precondition(first.activity == ["activate", "deactivate", "activate", "show", "hide", "deactivate"])
        precondition(editor.owner == nil && modules.modules.isEmpty && tools.groups.isEmpty)
        precondition(FileTransfer.textReceiver(in: modules, layout: layout) == nil)
        let relaunched = ModuleRegistry(defaults: store)
        add(relaunched)
        precondition(instances == 1 && relaunched.modules.isEmpty && relaunched.removedBundles.map(\.id) == ["text"])
        precondition(!modules.register(first) && !modules.restore("absent"))
        precondition(modules.restore("text") && !modules.restore("text") && instances == 2)
        let fresh = modules.modules[0] as! Card
        precondition(fresh !== first && fresh.connected == 1 && !modules.isEnabled(first))
        precondition(!tools.perform(snapshot) && previousHost.reveal(for: .seconds(2)) == false)
        precondition(tools.perform(tools.groups[0].entries[1].key))
        previousHost.dismissEditor()
        precondition(editor.owner == "text")
        modules.setEnabled(false, for: fresh)
        precondition(modules.remove(fresh) && !reg.remove(a))
        precondition(store.stringArray(forKey: "modules.removed") == ["text"])
        precondition(!modules.availableForPlugin("text"))
        // 随附与独立两种发行方式共用标识。只有用户移除随附版后才能导入。
        modules.bundle("quota", "quota", package: .available) { Card("quota") }
        let bundled = modules.modules[0]
        modules.bundle("after", "after") { Card("after") }
        precondition(!modules.registerPlugin(Card("quota")))
        precondition(modules.remove(bundled) && modules.availableForPlugin("quota"))
        let imported = Card("quota")
        precondition(modules.registerPlugin(imported))
        precondition(modules.isPlugin(imported) && !modules.canRemove(imported))
        precondition(!modules.restore("quota") && modules.removedBundles.map(\.id) == ["text"])
        precondition(modules.detach(imported) && modules.restore("quota"))
        precondition(modules.modules.map(\.id) == ["quota", "after"], "切回随附模块须保持原顺序")
        modules.shutdown()
        // 在旧版先安装独立包的用户，升级时只恢复原有安装。
        let upgrade = ModuleRegistry(defaults: store)
        upgrade.bundle("quota", "quota", package: .installed) { fatalError("已有独立安装") }
        precondition(upgrade.registerPlugin(imported) && upgrade.modules.count == 1)
        precondition(upgrade.detach(imported) && upgrade.removedBundles.last?.id == "quota")
        upgrade.shutdown()
        print("双渠道模块通过 · 冲突、移除、独立安装、恢复和升级")
        print("模块移除通过 · 冷启动跳过构造、旧宿主和菜单失效、关窗、重装接回动作、保护扩展")
        print("宿主检查通过 · 旧配置、扩展排序、文本路由、重复标识、临时展示、编辑授权与退出清理")
    }
}
