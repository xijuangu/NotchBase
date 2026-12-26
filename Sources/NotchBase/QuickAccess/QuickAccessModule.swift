import AppKit
import SwiftUI
#if canImport(NotchBaseSDK)
import NotchBaseSDK
#endif

enum QuickAccessTerminal: String, Codable {
    case terminal, iTerm

    var title: String { self == .iTerm ? "iTerm2" : "macOS 终端" }
    var actionTitle: String { self == .iTerm ? "在 iTerm2 中打开" : "在 macOS 终端中打开" }
    var bundleID: String { self == .iTerm ? "com.googlecode.iterm2" : "com.apple.Terminal" }

    /// 点按时解析路径。终端接收所选文件夹或普通文件所在的本地目录。
    static func directory(for url: URL) -> URL? {
        func safe(_ path: String) -> Bool {
            guard path.hasPrefix("/"), !path.hasPrefix("//"), path.utf8.count <= 4096 else { return false }
            return path.unicodeScalars.allSatisfy { scalar in
                switch scalar.properties.generalCategory {
                case .control, .lineSeparator, .paragraphSeparator: false
                case .format: scalar.value == 0x200D || scalar.value == 0x200C
                default: true
                }
            }
        }

        guard url.isFileURL, ["", "localhost"].contains(url.host?.lowercased() ?? ""),
              url.user == nil, url.password == nil, url.port == nil, url.query == nil, url.fragment == nil,
              url.pathExtension.lowercased() != "app", safe(url.path) else { return nil }
        var info = stat()
        var volume = statfs()
        guard stat(url.path, &info) == 0 else { return nil }
        let folder: URL
        switch info.st_mode & S_IFMT {
        case S_IFDIR: folder = url
        case S_IFREG: folder = url.deletingLastPathComponent()
        default: return nil
        }
        let target = URL(fileURLWithPath: folder.path, isDirectory: true).resolvingSymlinksInPath()
        let path = target.path
        guard safe(path), target.pathExtension.lowercased() != "app",
              stat(path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR, access(path, X_OK) == 0,
              statfs(path, &volume) == 0, volume.f_flags & UInt32(MNT_LOCAL) != 0 else { return nil }
        return target
    }
}

/// 只在用户选择动作时访问入口路径，选择终端时另查系统应用注册。
@MainActor
protocol QuickAccessWorkspace: AnyObject {
    func choose(_ completion: @escaping @MainActor ([URL]) -> Void)
    func cancel()
    func exists(_ url: URL) -> Bool
    func open(_ url: URL) -> Bool
    func reveal(_ url: URL)
    func application(bundleID: String) -> URL?
    func open(_ directory: URL, in application: URL) async throws
}

@MainActor
private final class MacQuickAccessWorkspace: QuickAccessWorkspace {
    private var chooser: NSOpenPanel?

    func choose(_ completion: @escaping @MainActor ([URL]) -> Void) {
        let panel = NSOpenPanel()
        panel.title = "选择应用、文件或文件夹"
        panel.prompt = "添加入口"
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.canCreateDirectories = false
        panel.treatsFilePackagesAsDirectories = false
        panel.resolvesAliases = false
        panel.allowsMultipleSelection = true
        chooser = panel
        NSApp.activate()
        panel.begin { [weak self, weak panel] response in
            guard let self, let panel, self.chooser === panel else { return }
            self.chooser = nil
            completion(response == .OK ? panel.urls : [])
        }
    }

    func cancel() {
        let panel = chooser
        chooser = nil
        panel?.cancel(nil)
    }

    func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }
    func open(_ url: URL) -> Bool { NSWorkspace.shared.open(url) }
    func reveal(_ url: URL) { NSWorkspace.shared.activateFileViewerSelecting([url]) }
    func application(bundleID: String) -> URL? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) }
    func open(_ directory: URL, in application: URL) async throws {
        _ = try await NSWorkspace.shared.open([directory], withApplicationAt: application, configuration: .init())
    }
}

@MainActor
final class QuickAccessModule: ConfigurableModule, AdaptiveCardModule, ModuleActionProviding, HostedModule, ObservableObject {
    let id = "dev.notchbase.quick-access"
    let title = "常用入口"
    let icon = "star.square"
    let summary = "一键打开应用、文件或文件夹"
    let isEnabledByDefault = false

    struct Options: Codable, Equatable {
        static let pageSizes = 1...10
        var showsFolder = true
        var showsShortcuts = true
        var terminal: QuickAccessTerminal?
        var pageSize = 3 {
            didSet { if !Self.pageSizes.contains(pageSize) { pageSize = oldValue } }
        }

        init() {}

        // 逐项解码，旧版缺少的分页选项沿用默认值。
        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            showsFolder = (try? values.decode(Bool.self, forKey: .showsFolder)) ?? showsFolder
            showsShortcuts = (try? values.decode(Bool.self, forKey: .showsShortcuts)) ?? showsShortcuts
            terminal = try? values.decode(QuickAccessTerminal.self, forKey: .terminal)
            if let size = try? values.decode(Int.self, forKey: .pageSize), Self.pageSizes.contains(size) {
                pageSize = size
            }
        }
    }

    struct Entry: Identifiable, Codable, Equatable {
        let id: UUID
        let url: URL

        var name: String { url.lastPathComponent.isEmpty ? "/" : url.lastPathComponent }
        var folder: String {
            let parent = url.deletingLastPathComponent().lastPathComponent
            return parent.isEmpty ? "/" : parent
        }
        var isApplication: Bool { url.pathExtension.lowercased() == "app" }
        var symbol: String {
            if isApplication { return "app.fill" }
            return url.hasDirectoryPath ? "folder.fill" : "doc.fill"
        }
    }

    private static let entriesKey = "modules.data.quick-access.entries"
    private let defaults: UserDefaults
    private let store: ModuleSettingsStore<Options>
    private let workspace: any QuickAccessWorkspace
    private(set) var terminalRequest: Task<Void, Never>?
    private weak var host: (any ModuleHost)?
    private var selection: UUID?
    private var active = false
    var pageSize: Int { options.pageSize }
    @Published var options: Options {
        didSet {
            guard options != oldValue else { return }
            if oldValue.pageSize != pageSize {
                // 只根据序号定位，让之前的首项仍出现在当前页。
                page = page * oldValue.pageSize / pageSize
            }
            if oldValue.terminal != options.terminal { terminalRequest?.cancel() }
            store.save(options)
        }
    }
    @Published private(set) var entries: [Entry]
    @Published private(set) var page = 0
    @Published private(set) var warnings: [UUID: String] = [:]

    // 首次选择终端时，优先沿用旧项目终端的外部应用偏好。
    private lazy var initialTerminal: QuickAccessTerminal = {
        struct Previous: Codable, Equatable { let destination: QuickAccessTerminal? }
        let former = ModuleSettingsStore("project-terminal", initial: Previous(destination: nil), defaults: defaults)
        if let destination = former.load().destination { return destination }
        return hasITerm ? .iTerm : .terminal
    }()

    var hasITerm: Bool { workspace.application(bundleID: QuickAccessTerminal.iTerm.bundleID) != nil }
    var preferredTerminal: QuickAccessTerminal {
        get { options.terminal ?? initialTerminal }
        set { options.terminal = newValue }
    }

    init(defaults: UserDefaults = .standard, workspace: (any QuickAccessWorkspace)? = nil) {
        self.defaults = defaults
        self.workspace = workspace ?? MacQuickAccessWorkspace()
        let store = ModuleSettingsStore("quick-access", initial: Options(), defaults: defaults)
        self.store = store
        options = store.load()
        let saved = defaults.data(forKey: Self.entriesKey).flatMap { try? JSONDecoder().decode([Entry].self, from: $0) }
        entries = Self.validEntries(saved ?? [])
    }

    func connect(to host: any ModuleHost) { self.host = host }
    func makeCompactLeadingView() -> AnyView? {
        AnyView(CompactSummary(model: self, title: "入口") { "\($0.entries.count) 项" })
    }
    func makeExpandedView() -> AnyView { AnyView(QuickAccessCard(model: self)) }
    func makeSettingsView() -> AnyView { AnyView(QuickAccessSettings(model: self)) }
    func restoreDefaults() { options = store.initial }

    func activationDidChange(isActive: Bool) {
        active = isActive
        guard !active else { return }
        terminalRequest?.cancel()
        if selection != nil {
            selection = nil
            workspace.cancel()
        }
    }

    var pageCount: Int { max(1, (entries.count + pageSize - 1) / pageSize) }
    var visible: ArraySlice<Entry> { entries.dropFirst(page * pageSize).prefix(pageSize) }

    func movePage(forward: Bool) {
        page = (page + (forward ? 1 : pageCount - 1)) % pageCount
    }

    var moduleActions: [ModuleAction] {
        guard active else { return [] }
        var actions = [ModuleAction(id: "add", title: "添加常用入口…", icon: "plus") { [weak self] in self?.choose() }]
        if options.showsShortcuts {
            for entry in entries.prefix(6) {
                let title = "打开 " + entry.name + (options.showsFolder ? " · " + entry.folder : "")
                actions.append(ModuleAction(id: "open-" + entry.id.uuidString, title: title, icon: entry.symbol) {
                    [weak self, id = entry.id] in self?.open(id)
                })
            }
        }
        return actions
    }

    /// 选择结果和已保存的记录统一校验路径格式，保留符号链接。
    private static func validEntries(_ items: [Entry]) -> [Entry] {
        var paths = Set<String>()
        var ids = Set<UUID>()
        return items.compactMap { item in
            let url = item.url
            guard url.isFileURL, ["", "localhost"].contains(url.host?.lowercased() ?? ""),
                  url.user == nil, url.password == nil, url.port == nil,
                  url.query == nil, url.fragment == nil, url.path.hasPrefix("/"), !url.path.contains("\0")
            else { return nil }
            let normalized = url.standardizedFileURL
            guard !paths.contains(normalized.path), ids.insert(item.id).inserted else { return nil }
            paths.insert(normalized.path)
            return Entry(id: item.id, url: normalized)
        }
    }

    func choose() {
        guard active, selection == nil else { return }
        let request = UUID()
        selection = request
        workspace.choose { [weak self] urls in
            guard let self, self.active, self.selection == request else { return }
            self.selection = nil
            let incoming = Self.validEntries(urls.map { Entry(id: UUID(), url: $0) })
            guard !incoming.isEmpty else { return }
            let existing = Dictionary(uniqueKeysWithValues: self.entries.map { ($0.url.path, $0.id) })
            let paths = Set(incoming.map(\.url.path))
            let front = incoming.map { Entry(id: existing[$0.url.path] ?? $0.id, url: $0.url) }
            for entry in front { self.warnings.removeValue(forKey: entry.id) }
            self.entries = front + self.entries.filter { !paths.contains($0.url.path) }
            self.page = 0
            self.saveEntries()
            self.host?.reveal(for: .seconds(3))
        }
    }

    private func saveEntries() {
        if entries.isEmpty {
            defaults.removeObject(forKey: Self.entriesKey)
        } else if let data = try? JSONEncoder().encode(entries) {
            defaults.set(data, forKey: Self.entriesKey)
        }
    }

    func moveToFront(_ id: UUID) {
        guard active, let index = entries.firstIndex(where: { $0.id == id }), index > 0 else { return }
        var reordered = entries
        reordered.insert(reordered.remove(at: index), at: 0)
        entries = reordered
        page = 0
        saveEntries()
    }

    func openHint(_ entry: Entry) -> String {
        "打开 " + (options.showsFolder ? entry.url.path : entry.name)
    }

    func remove(_ id: UUID) {
        guard active, let index = entries.firstIndex(where: { $0.id == id }) else { return }
        entries.remove(at: index)
        warnings.removeValue(forKey: id)
        page = min(page, pageCount - 1)
        saveEntries()
    }

    func openInTerminal(_ id: UUID) {
        guard active, let entry = entries.first(where: { $0.id == id }), !entry.isApplication else { return }
        terminalRequest?.cancel()
        let terminal = preferredTerminal
        terminalRequest = Task { [weak self] in
            let directory = await Task.detached(priority: .userInitiated) {
                QuickAccessTerminal.directory(for: entry.url)
            }.value
            guard !Task.isCancelled, let self, active, entries.contains(entry) else { return }
            guard let directory else {
                terminalFailure("请检查文件夹位置和磁盘连接", for: id)
                return
            }
            guard let application = workspace.application(bundleID: terminal.bundleID) else {
                terminalFailure("未找到 \(terminal.title)，请在模块设置中更换终端", for: id)
                return
            }
            warnings.removeValue(forKey: id)
            do { try await workspace.open(directory, in: application) }
            catch { terminalFailure("\(terminal.title) 无法打开此文件夹", for: id) }
        }
    }

    private func terminalFailure(_ message: String, for id: UUID) {
        guard active, !Task.isCancelled, let index = entries.firstIndex(where: { $0.id == id }) else { return }
        warnings[id] = message
        page = index / pageSize
        host?.reveal(for: .seconds(4))
    }

    /// 按标识定位入口，保证列表重排后菜单仍可打开原项目。
    func open(_ id: UUID, inFinder: Bool = false) {
        guard active, let index = entries.firstIndex(where: { $0.id == id }) else { return }
        let url = entries[index].url
        if !workspace.exists(url) {
            warnings[id] = "暂时无法打开，点击重试"
        } else if inFinder {
            warnings.removeValue(forKey: id)
            workspace.reveal(url)
            return
        } else if workspace.open(url) {
            warnings.removeValue(forKey: id)
            return
        } else {
            warnings[id] = "打开失败，可在访达中查看原文件"
        }
        page = index / pageSize
        host?.reveal(for: .seconds(4))
    }
}

private struct QuickAccessCard: View {
    @ObservedObject var model: QuickAccessModule

    var body: some View {
        VStack(spacing: 5) {
            if model.entries.isEmpty {
                HStack(spacing: 10) {
                    Image(systemName: "star.fill").font(.system(size: 16, weight: .medium))
                        .foregroundStyle(.mint).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("选择应用、文件或文件夹").font(.system(size: 12, weight: .medium))
                        Text("按住 ⌘ 可选择多项").font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    NotchButton(title: "添加入口", action: model.choose)
                }
                .padding(.horizontal, 12).frame(minHeight: 58)
                .background(.mint.opacity(0.045), in: RoundedRectangle(cornerRadius: 10))
            } else {
                CardPageRows(slots: min(model.entries.count, model.pageSize), allowsColumns: true) {
                    ForEach(model.visible) { entry in
                        row(entry).transition(.asymmetric(insertion: .opacity, removal: .identity))
                    }
                }
                HStack(spacing: 7) {
                    IconButton(systemName: "plus", accessibilityLabel: "添加入口", action: model.choose)
                    Text("\(model.entries.count) 项").foregroundStyle(.secondary)
                    Spacer()
                    if model.pageCount > 1 {
                        CardPageControls(subject: "入口", page: model.page, count: model.pageCount, turn: model.movePage)
                    }
                }
                .frame(height: 24).font(.system(size: 11, weight: .medium)).monospacedDigit()
            }
        }
        .animateChange(.layout, for: model.visible)
        .animateChange(.feedback, for: model.warnings)
        .animateChange(.layout, for: model.options.showsFolder)
    }

    private func row(_ entry: QuickAccessModule.Entry) -> some View {
        let warning = model.warnings[entry.id]
        let name = entry.name + (model.options.showsFolder ? "，" + entry.folder : "")
        return HStack(spacing: 6) {
            Button { model.open(entry.id) } label: {
                HStack(spacing: 9) {
                    Image(systemName: warning == nil ? entry.symbol : "exclamationmark.triangle.fill")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(warning == nil ? Color.mint : .orange)
                        .frame(width: 26, height: 26)
                        .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 7))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.name).font(.system(size: 12, weight: .medium))
                        if let warning {
                            Text(warning).font(.system(size: 11)).foregroundStyle(.orange)
                        } else if model.options.showsFolder {
                            Text(entry.folder).font(.system(size: 11)).foregroundStyle(.secondary)
                        }
                    }
                    .lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading).contentShape(Rectangle())
            }
            .buttonStyle(IslandPressStyle())
            .help(model.openHint(entry)).privacySensitive()
            .accessibilityLabel("打开 " + name).accessibilityValue(warning ?? "")
            Menu {
                if !entry.isApplication {
                    let suffix = entry.url.hasDirectoryPath ? "" : "所在文件夹"
                    Button(model.preferredTerminal.actionTitle + suffix) { model.openInTerminal(entry.id) }
                }
                Button("在访达中显示") { model.open(entry.id, inFinder: true) }
                if model.entries.first?.id != entry.id {
                    Button("移到最前") { model.moveToFront(entry.id) }
                }
                Divider()
                Button("移除入口") { model.remove(entry.id) }
            } label: {
                Image(systemName: "ellipsis").frame(width: 24, height: 24)
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width: 24, height: 24)
            .help("更多操作").accessibilityLabel(name + " 的更多操作")
        }
        .padding(.horizontal, 8).padding(.vertical, 3)
        .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 9))
    }
}

private struct QuickAccessSettings: View {
    @ObservedObject var model: QuickAccessModule

    var body: some View {
        PreferenceGroup("入口显示") {
            PreferenceRow {
                Text("每页最多显示")
                Spacer()
                Picker("每页最多显示", selection: $model.options.pageSize) {
                    ForEach(QuickAccessModule.Options.pageSizes, id: \.self) { size in
                        Text("\(size) 项").tag(size)
                    }
                }
                .labelsHidden().frame(width: 100)
            }
            Divider()
            PreferenceRow {
                PreferenceToggle("显示所在文件夹", isOn: $model.options.showsFolder)
            }
            Divider()
            PreferenceRow {
                PreferenceToggle("在「快捷操作」中显示前 6 个入口", isOn: $model.options.showsShortcuts)
            }
        }
        Text("右键点击面板，或在设置中按 ⌘K，再选择「常用入口」。")
            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        PreferenceGroup("打开方式") {
            PreferenceRow {
                Text("首选终端")
                Spacer()
                let installed = model.hasITerm
                Picker("首选终端", selection: $model.preferredTerminal) {
                    Text("macOS 终端").tag(QuickAccessTerminal.terminal)
                    if installed || model.preferredTerminal == .iTerm {
                        Text(installed ? "iTerm2" : "iTerm2（未安装）").tag(QuickAccessTerminal.iTerm)
                    }
                }
                .labelsHidden().fixedSize()
                .disabled(!installed && model.preferredTerminal == .terminal)
                .help(installed ? "选择打开文件夹的终端" : "安装 iTerm2 后即可在这里选择")
            }
        }
        Text("点击入口旁的「…」，用首选终端进入文件夹或文件所在目录。")
            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}
