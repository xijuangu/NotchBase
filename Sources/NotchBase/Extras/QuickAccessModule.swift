import AppKit
import SwiftUI

/// 仅在用户选择动作时接触文件系统。注册、设置预览和生成快捷操作都只使用本地记录。
@MainActor
protocol QuickAccessWorkspace: AnyObject {
    func choose(_ completion: @escaping @MainActor ([URL]) -> Void)
    func cancel()
    func exists(_ url: URL) -> Bool
    func open(_ url: URL) -> Bool
    func reveal(_ url: URL)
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
}

@MainActor
final class QuickAccessModule: ConfigurableModule, ModuleActionProviding, HostedModule, ObservableObject {
    let id = "quick-access"
    let title = "常用入口"
    let icon = "star.square"
    let summary = "一键打开常用的应用、文件或项目目录"
    let isEnabledByDefault = false

    struct Options: Codable, Equatable {
        var showsFolder = true
        var showsShortcuts = true
    }

    struct Entry: Identifiable, Codable, Equatable {
        let id: UUID
        let url: URL

        var name: String { url.lastPathComponent.isEmpty ? "/" : url.lastPathComponent }
        var folder: String {
            let parent = url.deletingLastPathComponent().lastPathComponent
            return parent.isEmpty ? "/" : parent
        }
        var symbol: String {
            if url.pathExtension.lowercased() == "app" { return "app.fill" }
            return url.hasDirectoryPath ? "folder.fill" : "doc.fill"
        }
    }

    private static let entriesKey = "modules.data.quick-access.entries"
    private let defaults: UserDefaults
    private let store: ModuleSettingsStore<Options>
    private let workspace: any QuickAccessWorkspace
    private weak var host: (any ModuleHost)?
    private var selection: UUID?
    private var active = false
    private let pageSize = 3
    @Published var options: Options { didSet { store.save(options) } }
    @Published private(set) var entries: [Entry]
    @Published private(set) var page = 0
    @Published private(set) var warnings: [UUID: String] = [:]

    init(defaults: UserDefaults = .standard, workspace: (any QuickAccessWorkspace)? = nil) {
        self.defaults = defaults
        self.workspace = workspace ?? MacQuickAccessWorkspace()
        let store = ModuleSettingsStore(id, initial: Options(), defaults: defaults)
        self.store = store
        options = store.load()
        let saved = defaults.data(forKey: Self.entriesKey).flatMap { try? JSONDecoder().decode([Entry].self, from: $0) }
        entries = Self.validEntries(saved ?? [])
    }

    func connect(to host: any ModuleHost) { self.host = host }
    func makeExpandedView() -> AnyView { AnyView(QuickAccessCard(model: self)) }
    func makeSettingsView() -> AnyView { AnyView(QuickAccessSettings(model: self)) }
    func restoreDefaults() { options = store.initial }

    func activationDidChange(isActive: Bool) {
        active = isActive
        if !active, selection != nil {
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

    /// 选择结果和已保存的记录统一校验。不解析符号链接，也不在启动时探测路径。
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

    /// 只响应当前列表中的稳定标识，过期的菜单操作不能打开重排后的邻项。
    func open(_ id: UUID, inFinder: Bool = false) {
        guard active, let index = entries.firstIndex(where: { $0.id == id }) else { return }
        let url = entries[index].url
        if !workspace.exists(url) {
            warnings[id] = "原件暂不可用，点按重试"
        } else if inFinder {
            warnings.removeValue(forKey: id)
            workspace.reveal(url)
            return
        } else if workspace.open(url) {
            warnings.removeValue(forKey: id)
            return
        } else {
            warnings[id] = "打开失败，可在访达中查看"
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
                        Text("只在这台 Mac 上保留入口").font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    NotchButton(title: "添加入口", action: model.choose)
                }
                .padding(.horizontal, 12).frame(minHeight: 58)
                .background(.mint.opacity(0.045), in: RoundedRectangle(cornerRadius: 10))
            } else {
                ForEach(model.visible) { entry in row(entry).transition(.opacity) }
                HStack(spacing: 7) {
                    IconButton(systemName: "plus", accessibilityLabel: "添加入口", action: model.choose)
                    Text("\(model.entries.count) 项").foregroundStyle(.secondary)
                    Spacer()
                    if model.pageCount > 1 {
                        IconButton(systemName: "chevron.left", accessibilityLabel: "上一组入口") {
                            model.movePage(forward: false)
                        }
                        Text("\(model.page + 1) / \(model.pageCount)")
                            .accessibilityLabel("入口分组")
                            .accessibilityValue("第 \(model.page + 1) 组，共 \(model.pageCount) 组")
                            .accessibilityAdjustableAction { model.movePage(forward: $0 == .increment) }
                        IconButton(systemName: "chevron.right", accessibilityLabel: "下一组入口") {
                            model.movePage(forward: true)
                        }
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
                Button("在访达中显示") { model.open(entry.id, inFinder: true) }
                if model.entries.first?.id != entry.id {
                    Button("移到最前") { model.moveToFront(entry.id) }
                }
                Divider()
                Button("移除入口，保留原件") { model.remove(entry.id) }
            } label: {
                Image(systemName: "ellipsis").frame(width: 24, height: 24)
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width: 24, height: 24)
            .help("在访达中显示、排序或移除入口").accessibilityLabel(name + " 的更多操作")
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
                PreferenceToggle("显示所在文件夹名称", isOn: $model.options.showsFolder)
            }
            Divider()
            PreferenceRow {
                PreferenceToggle("在快捷操作中列出前 6 个入口", isOn: $model.options.showsShortcuts)
            }
        }
        Text("点入口旁的「…」可在访达中显示、移到最前或移除。停用和恢复默认设置会保留本机列表，移除入口会保留原件。")
            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}
