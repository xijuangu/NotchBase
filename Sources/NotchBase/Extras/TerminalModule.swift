import SwiftUI

@MainActor
final class TerminalModule: WorkspaceModule, ModuleWithTemporaryWork, ConfigurableModule, ModuleActionProviding, HostedModule, ObservableObject {
    let id = "project-terminal"
    let title = "项目终端"
    let icon = "terminal"
    let summary = "在项目目录打开 zsh，关窗后保留会话"
    let isEnabledByDefault = false

    struct Options: Codable, Equatable {
        var folder: URL?
        var fontSize = 14
        var theme: TerminalTheme = .midnight
        var profiles: [TerminalProfile] = []
        var dropsFromTop = false
        var alertLongCommands = false
        var commandMarks = true
        var commandTitles = true
        var favorites: [String] = []
        var excludedPrefixes = ""
        var fileDrops = true
        var editor: TerminalEditor = .automatic
        var projects: [TerminalProject] = []
        var launchProject: UUID?

        init() {}
        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            folder = try values.decodeIfPresent(URL.self, forKey: .folder)
            fontSize = try values.decodeIfPresent(Int.self, forKey: .fontSize) ?? fontSize
            theme = try values.decodeIfPresent(TerminalTheme.self, forKey: .theme) ?? .midnight
            profiles = TerminalProfile.validated((try? values.decode([TerminalProfile].self, forKey: .profiles)) ?? [])
            dropsFromTop = try values.decodeIfPresent(Bool.self, forKey: .dropsFromTop) ?? false
            alertLongCommands = try values.decodeIfPresent(Bool.self, forKey: .alertLongCommands) ?? false
            commandMarks = try values.decodeIfPresent(Bool.self, forKey: .commandMarks) ?? true
            commandTitles = try values.decodeIfPresent(Bool.self, forKey: .commandTitles) ?? true
            excludedPrefixes = String(((try? values.decode(String.self, forKey: .excludedPrefixes)) ?? "").prefix(256))
            for line in (try? values.decode([String].self, forKey: .favorites)) ?? [] {
                if favorites.count == TerminalCommands.limit { break }
                if TerminalCommands.allowed(line), !favorites.contains(line) { favorites.append(line) }
            }
            fileDrops = try values.decodeIfPresent(Bool.self, forKey: .fileDrops) ?? true
            editor = (try? values.decode(TerminalEditor.self, forKey: .editor)) ?? .automatic
            projects = TerminalProject.validated((try? values.decode([TerminalProject].self, forKey: .projects)) ?? [])
            if let id = try? values.decode(UUID.self, forKey: .launchProject), projects.contains(where: { $0.id == id }) {
                launchProject = id
            }
        }
    }

    private let store: ModuleSettingsStore<Options>
    private weak var host: (any ModuleHost)?
    private var chooser: NSOpenPanel?
    private var active = false
    private var openingStyle: Bool?
    @Published private(set) var workspaceOpen = false
    var workspaceDropsFromTop: Bool { openingStyle ?? options.dropsFromTop }
    @Published var split: TerminalSplit?
    let find = TerminalFind()
    let workspaceMinimumSize = NSSize(width: 550, height: 290)
    let workspaceInitialSize = NSSize(width: 850, height: 500)
    enum Deck { case quick, blocks, projects }
    private(set) var projectPreview: UUID?
    @Published private(set) var deck: Deck?
    @Published private(set) var restoring: UUID?
    private var pendingSessions: [TerminalSession] = []
    private var restoreTask: Task<Void, Never>?
    @Published var pendingClose: TerminalSession?
    @Published var pendingRename: TerminalSession?
    var draftName = ""
    @Published var options: Options {
        didSet {
            store.save(options)
            if oldValue.fontSize != options.fontSize {
                for tab in tabs { tab.view.font = TerminalSession.font(options.fontSize) }
            }
            if oldValue.theme != options.theme {
                for tab in tabs { options.theme.palette.apply(to: tab.view) }
            }
            if oldValue.folder != options.folder { problem = nil }
            if deck == .quick || deck == .blocks,
               oldValue.commandMarks != options.commandMarks || oldValue.commandTitles != options.commandTitles ||
               oldValue.excludedPrefixes != options.excludedPrefixes { show(nil) }
            if oldValue.commandMarks != options.commandMarks || oldValue.fileDrops != options.fileDrops {
                for tab in tabs { configureInteraction(tab) }
            }
        }
    }
    @Published private(set) var tabs: [TerminalSession] = []
    @Published private(set) var selection: UUID?
    @Published private(set) var problem: String?

    init(defaults: UserDefaults = .standard) {
        let store = ModuleSettingsStore(id, initial: Options(), defaults: defaults)
        self.store = store
        var options = store.load()
        options.fontSize = max(11, min(19, options.fontSize))
        self.options = options
    }

    var disableWarning: String? {
        tabs.isEmpty ? nil : "将关闭全部终端标签，正在运行的命令可能中断。"
    }
    var quitWarning: String? { tabs.contains(where: \.isLive) ? disableWarning : nil }

    var folder: URL { options.folder ?? FileManager.default.homeDirectoryForCurrentUser }
    var folderTitle: String { options.folder.map { $0.lastPathComponent.isEmpty ? "/" : $0.lastPathComponent } ?? "个人主目录" }
    var selected: TerminalSession? { tabs.first { $0.id == selection } }
    var canCreate: Bool { tabs.count < 3 }
    var moduleActions: [ModuleAction] {
        var actions = [ModuleAction(id: "open", title: tabs.isEmpty ? "打开终端" : "回到终端", icon: icon) { [weak self] in
            self?.open()
        }, ModuleAction(id: "choose", title: "选择启动目录…", icon: "folder") { [weak self] in
            self?.choose()
        }]
        if !workspaceOpen {
            actions.append(ModuleAction(id: "alternate", title: options.dropsFromTop ? "用独立窗口打开" : "从刘海下拉",
                                        icon: options.dropsFromTop ? "macwindow" : "rectangle.topthird.inset.filled") { [weak self] in
                guard let self else { return }
                open(drop: !options.dropsFromTop)
            })
        }
        if tabs.count > 1 {
            for (index, tab) in tabs.enumerated() {
                actions.append(ModuleAction(id: tab.id.uuidString, title: "切到 \(index + 1) · \(tab.displayName)",
                                            icon: "rectangle.on.rectangle") { [weak self, weak tab] in
                    guard let self, let tab else { return }
                    select(tab)
                    open()
                })
            }
        }
        if tabs.isEmpty {
            if launchProject != nil {
                actions.append(ModuleAction(id: "single", title: "单独打开 · " + folderTitle, icon: "terminal") { [weak self] in
                    self?.open(single: true)
                })
            }
            for project in options.projects {
                actions.append(ModuleAction(id: project.actionID, title: "打开工作区 · " + project.name,
                                            icon: project.layoutIcon) { [weak self] in
                    self?.open(project: project)
                })
            }
        }
        return actions
    }
    func connect(to host: any ModuleHost) { self.host = host }
    func makeExpandedView() -> AnyView { AnyView(TerminalCard(model: self)) }
    func makeSettingsView() -> AnyView { AnyView(TerminalPreferences(model: self)) }
    func restoreDefaults() {
        var initial = store.initial
        initial.profiles = options.profiles
        initial.favorites = options.favorites
        initial.excludedPrefixes = options.excludedPrefixes
        initial.projects = options.projects
        options = initial
    }

    func activationDidChange(isActive: Bool) {
        active = isActive
        guard !isActive else { return }
        workspaceDidClose()
        let panel = chooser
        chooser = nil
        panel?.cancel(nil)
        for tab in tabs { tab.close() }
        tabs = []
        split = nil
        selection = nil
        problem = nil
    }

    private func open(drop: Bool? = nil, project: TerminalProject? = nil, single: Bool = false) {
        guard active, restoring == nil, let host else { return }
        let requested = tabs.isEmpty && !single ? (project ?? launchProject) : nil
        if let missing = requested?.missing {
            problem = "目录不可用 · " + missing.title
            host.reveal(for: .seconds(4))
            return
        }
        openingStyle = drop
        defer { openingStyle = nil }
        problem = nil
        let opened = host.presentEditor(title: "zsh", content: AnyView(TerminalWorkspace(model: self)))
        if opened { workspaceOpen = true }
        if opened && tabs.isEmpty {
            if let requested {
                restore(requested.id)
                return
            }
            newSession()
            if tabs.isEmpty {
                host.dismissEditor()
                host.reveal(for: .seconds(4))
            }
        }
        if !opened && !workspaceOpen {
            problem = "请先完成已打开的编辑窗口"
            host.reveal(for: .seconds(3))
        }
    }

    private func configureInteraction(_ tab: TerminalSession) {
        tab.navigation.enabled = options.commandMarks
        tab.view.allowsFileDrops = options.fileDrops
    }

    func newSession() { _ = createSession(in: folder) }

    @discardableResult
    func createSession(in folder: URL) -> TerminalSession? {
        guard active, canCreate, restoring == nil else { return nil }
        guard let tab = TerminalSession(folder: folder, size: options.fontSize, theme: options.theme) else {
            problem = "启动失败，请重新选择可访问的目录"
            return nil
        }
        problem = nil
        attach(tab)
        tabs.append(tab)
        select(tab)
        return tab
    }

    private func attach(_ tab: TerminalSession) {
        configureInteraction(tab)
        tab.onUpdate = { [weak self] in self?.objectWillChange.send() }
        tab.view.wantsFocus = { [weak self, weak tab] in
            guard let self, let tab else { return false }
            return tab.isSelected && deck == nil && restoring == nil && !find.isVisible && pendingClose == nil && pendingRename == nil
        }
        tab.view.onActivate = { [weak self, weak tab] in
            guard let self, let tab, !tab.isSelected || find.isVisible else { return }
            select(tab)
        }
        tab.onFinish = { [weak self, weak tab] result in
            guard let self, active, let tab,
                  tab.alertOnce || (options.alertLongCommands && result.duration >= .seconds(5)),
                  tab.view.window?.isKeyWindow != true else { return }
            host?.reveal(for: .seconds(4))
        }
    }

    func select(_ tab: TerminalSession) {
        guard restoring == nil, tabs.contains(where: { $0 === tab }) else { return }
        if deck != nil { show(nil) }
        if selected !== tab {
            selected?.navigation.dismissFile()
        }
        if find.isVisible { find.close(restoreFocus: false) }
        for item in tabs { item.isSelected = item === tab }
        tab.markRead()
        selection = tab.id
        tab.view.window?.makeFirstResponder(tab.view)
    }

    func end(_ tab: TerminalSession) {
        guard let index = tabs.firstIndex(where: { $0 === tab }) else { return }
        let survivor = partner(of: tab)
        if survivor != nil { split = nil }
        tab.close()
        tabs.remove(at: index)
        if selection == tab.id {
            if let next = survivor ?? tabs.last { select(next) } else { selection = nil }
        }
        if tabs.isEmpty { host?.dismissEditor() }
    }

    func requestClose(_ tab: TerminalSession) {
        if tab.isLive { pendingClose = tab } else { end(tab) }
    }

    func requestRename(_ tab: TerminalSession) {
        guard tabs.contains(where: { $0 === tab }) else { return }
        draftName = tab.nickname
        pendingRename = tab
    }

    func workspaceDidClose() {
        cancelRestore()
        show(nil)
        workspaceOpen = false
        for tab in tabs { tab.navigation.dismissFile() }
        pendingRename = nil
        draftName = ""
        if find.isVisible { find.close(restoreFocus: false) }
        pendingClose = nil
    }

    func handleWorkspaceKey(_ event: NSEvent) -> Bool {
        guard active, pendingClose == nil, pendingRename == nil, let tab = selected else { return false }
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        let key = event.charactersIgnoringModifiers?.lowercased()
        guard restoring == nil, !tab.view.hasMarkedText(),
              (tab.view.window?.firstResponder as? NSTextInputClient)?.hasMarkedText() != true else { return false }
        if flags == [.command, .shift], key == "p" { show(deck == .projects ? nil : .projects); return true }
        if flags == .command, key == "k" { show(deck == .quick ? nil : .quick); return true }
        if flags == .command, key == "b" || key == "y", options.commandMarks {
            show(deck == .blocks ? nil : .blocks)
            return true
        }
        if flags == .command, key == "f" { openFind(); return true }
        if deck != nil, flags.isEmpty, event.keyCode == 53 { show(nil); return true }
        if deck != nil { return false }
        if (flags == .control || flags == [.control, .shift]), event.keyCode == 48,
           let index = tabs.firstIndex(where: { $0.id == tab.id }) {
            let delta = flags.contains(.shift) ? -1 : 1
            select(tabs[(index + delta + tabs.count) % tabs.count])
            return true
        }
        if !find.isVisible, handleNavigationKey(flags, key, event.keyCode, tab) { return true }
        if handlePaneKey(flags: flags, key: key, code: event.keyCode) { return true }
        if flags == [.command, .option], key == "a", tab.canTrack {
            tab.toggleAlert()
            return true
        }
        if flags == [.command, .shift], key == "g", find.isVisible {
            find.advance(backwards: true)
            return true
        }
        if flags == [.command, .shift], key == "+" || key == "=" {
            zoom(1)
            return true
        }
        guard flags == .command else { return false }
        switch key {
        case "t": newSession()
        case "i": requestRename(tab)
        case "g" where find.isVisible: find.advance()
        case "1", "2", "3":
            guard let key, let slot = Int(key), slot <= tabs.count else { return false }
            select(tabs[slot - 1])
        case "=", "+": zoom(1)
        case "-": zoom(-1)
        case "0": options.fontSize = Options().fontSize
        default: return false
        }
        return true
    }

    func openFind() {
        if deck != nil { show(nil) }
        guard let tab = selected else { return }
        tab.navigation.didType()
        find.open(tab.view)
    }

    func navigate(_ destination: TerminalMarks.Destination) {
        guard options.commandMarks, let tab = selected else { return }
        if deck != nil { show(nil) }
        if find.isVisible { find.close() }
        tab.navigation.jump(destination)
    }

    private func handleNavigationKey(_ flags: NSEvent.ModifierFlags, _ key: String?,
                                     _ code: UInt16, _ tab: TerminalSession) -> Bool {
        if flags == [.command, .shift], key == "o", tab.navigation.file?.hasDirectoryPath == false {
            tab.navigation.openEditor(options.editor)
            return true
        }
        if flags == [.command, .shift], key == "l" {
            tab.navigation.inspectSelection()
            return true
        }
        guard options.commandMarks else { return false }
        switch (flags, code) {
        case ([.command, .shift], 126): navigate(.previous)
        case ([.command, .shift], 125): navigate(.next)
        case ([.command, .control], 126): navigate(.previousFailure)
        case ([.command, .control], 125): navigate(.nextFailure)
        case (.command, 119): tab.navigation.resume()
        default:
            if flags == [.command, .shift], key == "j" { navigate(.lastFailure) }
            else { return false }
        }
        return true
    }

    func zoom(_ delta: Int) {
        options.fontSize = min(19, max(11, options.fontSize + delta))
    }

    func choose() {
        if let chooser { chooser.makeKeyAndOrderFront(nil); return }
        let panel = NSOpenPanel()
        panel.title = tabs.isEmpty && launchProject != nil ? "选择目录并改为单标签启动" : "选择新会话的启动目录"
        panel.prompt = "选择目录"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        chooser = panel
        NSApp.activate()
        panel.begin { [weak self, weak panel] result in
            guard let self, let panel, chooser === panel else { return }
            chooser = nil
            guard result == .OK, let url = panel.url else { return }
            guard TerminalSession.accepts(url) else { problem = "无法访问该目录"; return }
            var next = options
            next.folder = url
            if tabs.isEmpty { next.launchProject = nil }
            options = next
            problem = nil
        }
    }
}

extension TerminalModule {
    func show(_ next: Deck?, project: UUID? = nil) {
        guard restoring == nil, deck != next else { return }
        if let next {
            guard let tab = selected, !tab.view.hasMarkedText(),
                  (tab.view.window?.firstResponder as? NSTextInputClient)?.hasMarkedText() != true else { return }
            if next == .blocks && !options.commandMarks { return }
            if find.isVisible { find.close(restoreFocus: false) }
            tab.navigation.dismissFile()
            tab.view.window?.makeFirstResponder(nil)
        }
        projectPreview = project
        deck = next
        for tab in tabs { tab.view.interactionsSuspended = next != nil }
        if next == nil, let view = selected?.view { view.window?.makeFirstResponder(view) }
    }

    var switchBlocked: Bool {
        tabs.contains { $0.isBusy || $0.view.hasMarkedText() || $0.view.terminal.isCurrentBufferAlternate }
    }

    /// 有旧标签时只接受工作区面板确认后的请求。全组就绪前保留旧进程，关窗或停用时撤销。
    func restore(_ id: UUID, confirmed: Bool = false) {
        guard active, workspaceOpen, restoring == nil, pendingClose == nil, pendingRename == nil,
              tabs.isEmpty || (confirmed && deck == .projects),
              let project = options.projects.first(where: { $0.id == id }), project.valid else { return }
        guard !switchBlocked else { problem = "请等命令完成并退出全屏程序后再切换"; return }
        if let missing = project.missing {
            failRestore("无法访问目录 · " + missing.title)
        } else {
            prepare(project)
        }
    }

    private func prepare(_ project: TerminalProject) {
        problem = nil
        restoring = project.id
        for item in project.tabs {
            guard let fresh = TerminalSession(folder: item.folder, size: project.fontSize, theme: project.theme) else {
                failRestore("无法启动标签 · " + item.title)
                return
            }
            fresh.rename(item.name)
            pendingSessions.append(fresh)
        }
        restoreTask = Task { @MainActor [weak self] in
            for _ in 0..<150 {
                do { try await Task.sleep(for: .milliseconds(20)) } catch { return }
                guard let self, restoring == project.id else { return }
                if pendingSessions.contains(where: { !$0.isLive }) { break }
                if pendingSessions.allSatisfy(\.promptReady) {
                    commit(project)
                    return
                }
            }
            self?.failRestore("新会话未就绪，请检查工作目录后重试")
        }
    }

    private func commit(_ project: TerminalProject) {
        guard workspaceOpen, active, !switchBlocked, options.projects.contains(project),
              pendingSessions.count == project.tabs.count,
              zip(pendingSessions, project.tabs).allSatisfy({ tab, spec in
                  guard let actual = tab.projectDirectory else { return false }
                  return actual.resolvingSymlinksInPath().path == spec.folder.resolvingSymlinksInPath().path
              }) else {
            failRestore("工作区或目录有变化，已取消本次恢复")
            return
        }
        let previous = tabs
        let ready = pendingSessions
        pendingSessions = []
        restoreTask = nil
        restoring = nil
        projectPreview = nil
        deck = nil
        tabs = ready
        for tab in ready { attach(tab) }
        split = project.split(for: ready)
        var next = options
        next.fontSize = project.fontSize
        next.theme = project.theme
        if options != next { options = next }
        select(ready[project.selection])
        for tab in previous { tab.close() }
        problem = nil
    }

    private func cancelRestore() {
        restoreTask?.cancel()
        restoreTask = nil
        for tab in pendingSessions { tab.close() }
        pendingSessions = []
        restoring = nil
    }

    private func failRestore(_ reason: String) {
        cancelRestore()
        problem = reason
        if tabs.isEmpty {
            workspaceOpen = false
            host?.dismissEditor()
            host?.reveal(for: .seconds(4))
        }
    }
}
