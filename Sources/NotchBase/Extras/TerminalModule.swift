import SwiftUI

@MainActor
final class TerminalModule: ModuleWithTemporaryWork, ConfigurableModule, ModuleActionProviding, HostedModule, ObservableObject {
    let id = "project-terminal"
    let title = "项目终端"
    let icon = "terminal"
    let summary = "在项目目录打开 zsh，关窗后保留会话"
    let isEnabledByDefault = false

    struct Options: Codable, Equatable {
        var folder: URL?
        var fontSize = 13
    }

    private let store: ModuleSettingsStore<Options>
    private weak var host: (any ModuleHost)?
    private var chooser: NSOpenPanel?
    private var active = false
    private var nextNumber = 1
    @Published var options: Options {
        didSet {
            store.save(options)
            if oldValue.fontSize != options.fontSize {
                for tab in tabs { tab.view.font = TerminalSession.font(options.fontSize) }
            }
            if oldValue.folder != options.folder { problem = nil }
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
        [ModuleAction(id: "open", title: tabs.isEmpty ? "打开终端" : "回到终端", icon: icon) { [weak self] in
            self?.open()
        }, ModuleAction(id: "choose", title: "选择启动目录…", icon: "folder") { [weak self] in
            self?.choose()
        }]
    }
    func connect(to host: any ModuleHost) { self.host = host }
    func makeExpandedView() -> AnyView { AnyView(TerminalCard(model: self)) }
    func makeSettingsView() -> AnyView { AnyView(TerminalPreferences(model: self)) }
    func restoreDefaults() { options = store.initial }

    func activationDidChange(isActive: Bool) {
        active = isActive
        guard !isActive else { return }
        let panel = chooser
        chooser = nil
        panel?.cancel(nil)
        for tab in tabs { tab.close() }
        tabs = []
        selection = nil
        problem = nil
    }

    private func open() {
        guard active, let host else { return }
        problem = nil
        let opened = host.presentEditor(title: "zsh", content: AnyView(TerminalWorkspace(model: self)))
        if opened && tabs.isEmpty {
            newSession()
            if tabs.isEmpty {
                host.dismissEditor()
                host.reveal(for: .seconds(4))
            }
        }
        if !opened && selected?.view.window == nil {
            problem = "请先完成已打开的编辑窗口"
            host.reveal(for: .seconds(3))
        }
    }

    func newSession() {
        guard active, canCreate else { return }
        guard let tab = TerminalSession(number: nextNumber, folder: folder, size: options.fontSize) else {
            problem = "启动失败，请重新选择可访问的目录"
            return
        }
        tab.onExit = { [weak self] in self?.objectWillChange.send() }
        nextNumber += 1
        problem = nil
        tabs.append(tab)
        select(tab)
    }

    func select(_ tab: TerminalSession) {
        guard tabs.contains(where: { $0 === tab }) else { return }
        selection = tab.id
        tab.view.window?.makeFirstResponder(tab.view)
    }

    func end(_ tab: TerminalSession) {
        guard let index = tabs.firstIndex(where: { $0 === tab }) else { return }
        tab.close()
        tabs.remove(at: index)
        if selection == tab.id { selection = tabs.last?.id }
        if tabs.isEmpty { host?.dismissEditor() }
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
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(">_").font(.system(size: 17, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.mint).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(model.selected?.directoryName ?? model.folderTitle)
                        .font(.system(size: 13, weight: .semibold)).truncationMode(.middle)
                    Text(model.tabs.isEmpty ? "本地 zsh · 新会话" : "\(model.tabs.count) 个标签 · \(model.tabs.filter(\.isLive).count) 个会话运行中")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading).lineLimit(1)
                IconButton(systemName: "folder", accessibilityLabel: "选择新会话的启动目录", action: model.choose)
                NotchButton(title: model.tabs.isEmpty ? "打开终端" : "继续会话") { _ = perform("open") }
            }
            if let problem = model.problem {
                Text(problem).foregroundStyle(.orange).font(.caption)
            }
        }
        .padding(10)
        .background(.mint.opacity(0.055), in: RoundedRectangle(cornerRadius: 10))
        .animateChange(.layout, for: model.tabs.count)
    }
}

private struct TerminalWorkspace: View {
    @ObservedObject var model: TerminalModule
    @State private var pendingClose: TerminalSession?

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 6) {
                ForEach(model.tabs) { tab in
                    let selected = model.selection == tab.id
                    Button { model.select(tab) } label: {
                        HStack(spacing: 6) {
                            Circle().fill(tab.isLive ? Color.mint : .gray).frame(width: 6, height: 6)
                            Text("\(tab.number) · \(tab.directoryName)").truncationMode(.middle).lineLimit(1)
                        }
                        .padding(.horizontal, 10).frame(height: 27)
                        .background(selected ? Color.mint.opacity(0.16) : .clear, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityValue(tab.isLive ? "运行中" : "已退出")
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .help("启动目录 " + tab.folder.path)
                }
                Spacer(minLength: 4)
                Button(action: model.choose) { Image(systemName: "folder") }
                    .help("切换新会话的启动目录").accessibilityLabel("选择目录")
                Button(action: model.newSession) { Image(systemName: "plus") }
                    .keyboardShortcut("t", modifiers: .command)
                    .help(model.canCreate ? "新建标签 · ⌘T" : "最多保留 3 个标签")
                    .accessibilityLabel("新建终端标签").disabled(!model.canCreate)
            }
            if let tab = model.selected {
                EmbeddedTerminal(session: tab).id(tab.id)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(8).background(Color(white: 0.062), in: RoundedRectangle(cornerRadius: 10))
            } else {
                ContentUnavailableView("尚无会话", systemImage: "terminal", description: Text("选择可用目录，再按 ⌘T 新建标签。"))
            }
            HStack(spacing: 10) {
                if let problem = model.problem {
                    Text(problem).foregroundStyle(.orange)
                } else if let tab = model.selected, !tab.isLive {
                    Text("已退出 · 状态 \(tab.status.map { String($0) } ?? "未知")")
                } else {
                    Text("关闭窗口保留会话").foregroundStyle(.secondary)
                }
                Spacer(minLength: 5)
                Text("新标签 · \(model.folderTitle)").lineLimit(1).truncationMode(.middle)
                    .foregroundStyle(.secondary).help(model.folder.path)
                if let tab = model.selected {
                    Button(tab.isLive ? "结束会话…" : "关闭标签") {
                        if tab.isLive { pendingClose = tab } else { model.end(tab) }
                    }
                }
            }.font(.callout)
        }
        .frame(minWidth: 490, idealWidth: 760, maxWidth: .infinity, minHeight: 270, idealHeight: 410, maxHeight: .infinity)
        .alert("结束这个终端会话？", isPresented: Binding(get: { pendingClose != nil },
            set: { if !$0 { pendingClose = nil } }), presenting: pendingClose) { tab in
            Button("取消", role: .cancel) {}
            Button("结束会话", role: .destructive) { model.end(tab) }
        } message: { _ in Text("正在运行的命令可能中断。只想暂时隐藏时，请关闭窗口。") }
    }
}

private struct TerminalPreferences: View {
    @ObservedObject var model: TerminalModule
    var body: some View {
        PreferenceGroup("新会话") {
            PreferenceRow {
                Text(model.folder.path).lineLimit(1).truncationMode(.middle).help(model.folder.path)
                Spacer()
                Button("选择目录…", action: model.choose)
            }
            Divider()
            PreferenceRow {
                Text("字号")
                Spacer()
                Stepper("\(model.options.fontSize) pt", value: $model.options.fontSize, in: 11...19)
                    .monospacedDigit()
            }
        }
        Text("使用本机权限运行 zsh，跳过个人启动脚本。关窗后命令继续运行。停用模块或退出应用将结束会话。")
            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}
