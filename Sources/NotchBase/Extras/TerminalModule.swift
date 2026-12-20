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
        var fileDrops = true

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
            fileDrops = try values.decodeIfPresent(Bool.self, forKey: .fileDrops) ?? true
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
    @Published var historyVisible = false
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
            if oldValue.commandMarks != options.commandMarks || oldValue.fileDrops != options.fileDrops {
                if !options.commandMarks { historyVisible = false }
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
        return actions
    }
    func connect(to host: any ModuleHost) { self.host = host }
    func makeExpandedView() -> AnyView { AnyView(TerminalCard(model: self)) }
    func makeSettingsView() -> AnyView { AnyView(TerminalPreferences(model: self)) }
    func restoreDefaults() {
        var initial = store.initial
        initial.profiles = options.profiles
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

    private func open(drop: Bool? = nil) {
        guard active, let host else { return }
        openingStyle = drop
        defer { openingStyle = nil }
        problem = nil
        let opened = host.presentEditor(title: "zsh", content: AnyView(TerminalWorkspace(model: self)))
        if opened { workspaceOpen = true }
        if opened && tabs.isEmpty {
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
        guard active, canCreate else { return nil }
        guard let tab = TerminalSession(folder: folder, size: options.fontSize, theme: options.theme) else {
            problem = "启动失败，请重新选择可访问的目录"
            return nil
        }
        configureInteraction(tab)
        tab.onUpdate = { [weak self] in self?.objectWillChange.send() }
        tab.view.wantsFocus = { [weak self, weak tab] in
            guard let self, let tab else { return false }
            return tab.isSelected && !find.isVisible && pendingClose == nil && pendingRename == nil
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
        problem = nil
        tabs.append(tab)
        select(tab)
        return tab
    }

    func select(_ tab: TerminalSession) {
        guard tabs.contains(where: { $0 === tab }) else { return }
        if selected !== tab {
            historyVisible = false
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
        workspaceOpen = false
        historyVisible = false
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
        if (flags == .control || flags == [.control, .shift]), event.keyCode == 48,
           let index = tabs.firstIndex(where: { $0.id == tab.id }) {
            let delta = flags.contains(.shift) ? -1 : 1
            select(tabs[(index + delta + tabs.count) % tabs.count])
            return true
        }
        if !find.isVisible, !tab.view.hasMarkedText(), handleNavigationKey(flags, key, event.keyCode, tab) { return true }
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
        case "f": openFind()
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
        guard let tab = selected else { return }
        historyVisible = false
        tab.navigation.didType()
        find.open(tab.view)
    }

    func navigate(_ destination: TerminalMarks.Destination) {
        guard options.commandMarks, let tab = selected else { return }
        if find.isVisible { find.close() }
        historyVisible = false
        tab.navigation.jump(destination)
    }

    private func handleNavigationKey(_ flags: NSEvent.ModifierFlags, _ key: String?,
                                     _ code: UInt16, _ tab: TerminalSession) -> Bool {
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
            else if flags == .command, key == "y" { historyVisible.toggle() }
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
        panel.title = "选择新会话的启动目录"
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
            options.folder = url
            problem = nil
        }
    }
}

private struct TerminalCard: View {
    @ObservedObject var model: TerminalModule
    @Environment(\.performModuleAction) private var perform

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if model.tabs.isEmpty {
                HStack(spacing: 11) {
                    Button(action: model.choose) {
                        Image(systemName: "folder.fill").font(.system(size: 16))
                            .foregroundStyle(.mint)
                            .frame(width: 33, height: 33)
                            .background(.mint.opacity(0.11), in: RoundedRectangle(cornerRadius: 9))
                    }
                    .buttonStyle(IslandPressStyle())
                    .accessibilityLabel("选择启动目录").help("选择新标签的启动目录")
                    VStack(alignment: .leading, spacing: 3) {
                        Text(model.folderTitle).font(.system(size: 13, weight: .semibold))
                            .truncationMode(.middle)
                        Text(model.options.dropsFromTop ? "zsh · 下拉窗口" : "本地 zsh").font(.caption).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity, alignment: .leading).lineLimit(1)
                    Button { _ = perform("alternate") } label: {
                        Image(systemName: model.options.dropsFromTop ? "macwindow" : "rectangle.topthird.inset.filled")
                            .font(.system(size: 13)).foregroundStyle(.secondary)
                            .frame(width: 24, height: 28).contentShape(Rectangle())
                    }
                    .buttonStyle(IslandPressStyle())
                    .help(model.options.dropsFromTop ? "用独立窗口打开" : "从刘海下拉")
                    .accessibilityLabel(model.options.dropsFromTop ? "用独立窗口打开" : "从刘海下拉")
                    NotchButton(title: "打开终端") { _ = perform("open") }
                }
                .padding(.vertical, 3)
            } else {
                ForEach(Array(model.tabs.enumerated()), id: \.element.id) { index, tab in
                    let selected = model.selection == tab.id
                    Button { _ = perform(model.tabs.count == 1 ? "open" : tab.id.uuidString) } label: {
                        HStack(spacing: 10) {
                            Image(systemName: tab.isLive ? "chevron.right" : "stop.circle")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(selected ? Color.mint : Color.white.opacity(0.65))
                            Text(tab.displayName)
                                .font(.system(size: 12, weight: .medium, design: .monospaced))
                                .lineLimit(1).truncationMode(.middle)
                            Spacer(minLength: 2)
                            if tab.isLive && (tab.isBusy || tab.result != nil || tab.alertOnce) {
                                TerminalCommandStatus(tab: tab, accent: .mint, detail: .white.opacity(0.75))
                            } else {
                                Text(tab.isLive ? (tab.hasOutput ? "有新输出" : "继续") : "已退出")
                                    .font(.caption).foregroundStyle(tab.hasOutput ? Color.mint : Color.white.opacity(0.65))
                            }
                            Image(systemName: "arrow.up.forward").font(.caption)
                        }
                        .padding(.horizontal, 10).frame(height: 34)
                        .background(selected ? Color.mint.opacity(0.09) : Color.white.opacity(0.045),
                                    in: RoundedRectangle(cornerRadius: 8))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(IslandPressStyle())
                    .contextMenu {
                        if !model.workspaceOpen {
                            Button(model.options.dropsFromTop ? "用独立窗口打开" : "从刘海下拉") {
                                model.select(tab)
                                _ = perform("alternate")
                            }
                        }
                    }
                    .help("打开标签 \(index + 1) · \(tab.displayName)")
                }
            }
            if let problem = model.problem { Text(problem).foregroundStyle(.orange).font(.caption) }
        }
        .animateChange(.layout, for: model.tabs.count)
    }
}

private struct TerminalPreferences: View {
    @ObservedObject var model: TerminalModule
    private enum Section { case general, profiles, interaction }
    @State private var section = Section.general

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Picker("终端设置", selection: $section) {
                Text("常规").tag(Section.general)
                Text("配置档案").tag(Section.profiles)
                Text("导航与文件").tag(Section.interaction)
            }
            .labelsHidden().pickerStyle(.segmented)
            if section == .interaction {
                TerminalInteractionPreferences(model: model)
            } else if section == .profiles {
                PreferenceGroup("当前设置") {
                    PreferenceRow {
                        Image(systemName: "folder").foregroundStyle(.tint)
                        Text(TerminalSession.abbreviate(model.folder.path))
                            .lineLimit(1).truncationMode(.middle).help(model.folder.path)
                        Spacer()
                        Text("\(model.options.theme.title) · \(model.options.fontSize) pt")
                            .font(.callout).foregroundStyle(.secondary).fixedSize()
                    }
                }
                TerminalProfilePreferences(model: model)
                Text("在「常规」调整启动目录与外观后，回来保存为档案。终端窗口的文件夹菜单可直接应用档案。恢复默认设置会保留档案。")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                general
            }
        }
    }

    @ViewBuilder private var general: some View {
        PreferenceGroup("启动目录与外观") {
            PreferenceRow {
                Text(TerminalSession.abbreviate(model.folder.path)).lineLimit(1).truncationMode(.middle).help(model.folder.path)
                Spacer()
                Button("选择目录…", action: model.choose)
            }
            Divider()
            PreferenceRow {
                Text("配色")
                Spacer()
                Picker("配色", selection: $model.options.theme) {
                    ForEach(TerminalTheme.allCases, id: \.self) { theme in
                        Text(theme.title).tag(theme)
                    }
                }.labelsHidden().pickerStyle(.segmented).fixedSize()
            }
            Divider()
            PreferenceRow {
                Text("字号")
                Spacer()
                Stepper("\(model.options.fontSize) pt", value: $model.options.fontSize, in: 11...19)
                    .monospacedDigit()
            }
        }
        PreferenceGroup("窗口与提醒") {
            PreferenceRow { PreferenceToggle("从刘海下拉，切换应用时收起", isOn: $model.options.dropsFromTop) }
            Divider()
            PreferenceRow { PreferenceToggle("离开终端后，耗时满 5 秒的命令完成时提醒", isOn: $model.options.alertLongCommands) }
        }
        Text("窗口样式在下次开窗时生效。⌘W 关窗保留会话。本机 zsh 跳过个人启动脚本。停用模块或退出应用将结束会话。")
            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}
