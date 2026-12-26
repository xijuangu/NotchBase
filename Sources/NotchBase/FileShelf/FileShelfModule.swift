import AppKit
import SwiftUI
#if canImport(NotchBaseSDK)
import NotchBaseSDK
#endif

/// 文件中转通过本机路径引用原件。恢复列表时沿用投放顺序。
@MainActor
final class FileShelfModule: ModuleWithTemporaryWork, FileDropReceiving, ConfigurableModule, AdaptiveCardModule, ModuleActionProviding, HostedModule, ShelfRestoring, ObservableObject {
    let id = "dev.notchbase.file-shelf"
    let title = "文件中转"
    let icon = "tray.and.arrow.down"
    let summary = "暂放文件或文件夹，稍后拖到其他应用"
    let isEnabledByDefault = true
    var disableWarning: String? { snapshotWarning }
    var quitWarning: String? { snapshotWarning }
    var replacementWarning: String? {
        guard !files.isEmpty else { return nil }
        if !options.restoreOnLaunch {
            return "要保留当前列表，请开启「启动时恢复文件列表」。也可清空列表后重试，原文件会保留。"
        }
        guard snapshotWarning != nil else { return nil }
        return "文件列表保存失败。请重新开启「启动时恢复文件列表」保存路径，或清空列表后重试。"
    }
    let resetDescription = "将开启「启动时恢复文件列表」，文件路径会以明文保存在这台 Mac 上。"
    let removalDescription = "将清空列表和本机保存的路径，保留原文件。"
    let transferHelp = "列表只记录文件路径。清空列表会保留原文件。移动或重命名文件后，请重新拖入。使用外接磁盘上的文件前，请先连接磁盘。"

    struct Options: Codable, Equatable {
        var showsFolder = true
        var removeAfterDrag = false
        var restoreOnLaunch = true

        init() {}

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            showsFolder = (try? values.decode(Bool.self, forKey: .showsFolder)) ?? true
            removeAfterDrag = (try? values.decode(Bool.self, forKey: .removeAfterDrag)) ?? false
            restoreOnLaunch = (try? values.decode(Bool.self, forKey: .restoreOnLaunch)) ?? true
        }
    }

    private let store: ModuleSettingsStore<Options>
    private let snapshot: ShelfSnapshot
    private var restorePending = false
    @Published private(set) var snapshotWarning: String?
    @Published var options: Options {
        didSet {
            guard oldValue != options else { return }
            store.save(options)
            if oldValue.restoreOnLaunch != options.restoreOnLaunch {
                restorePending = false
                syncSnapshot()
            }
        }
    }
    @Published private(set) var files: [URL] = [] {
        didSet { if options.restoreOnLaunch && !restorePending { syncSnapshot() } }
    }
    @Published private(set) var page = 0
    @Published private(set) var unavailable: URL?
    @Published private(set) var confirmingClear = false
    let pageSize = 3
    private weak var host: (any ModuleHost)?
    private var chooser: NSOpenPanel?

    var pageCount: Int { files.isEmpty ? 0 : (files.count - 1) / pageSize + 1 }
    var visibleFiles: ArraySlice<URL> { files.dropFirst(page * pageSize).prefix(pageSize) }

    var moduleActions: [ModuleAction] {
        [ModuleAction(id: "choose-files", title: "添加文件或文件夹…", icon: "folder.badge.plus") { [weak self] in
            self?.chooseFiles()
        }]
    }

    init(defaults: UserDefaults = .standard, snapshot: ShelfSnapshot = ShelfSnapshot("files")) {
        // 两种安装来源都沿用原有偏好键，列表单独保存在 files.plist。
        let store = ModuleSettingsStore("file-shelf", initial: Options(), defaults: defaults)
        self.store = store
        self.snapshot = snapshot
        self.options = store.load()
        if options.restoreOnLaunch { restoreSnapshot() }
    }

    // 恢复过程中暂停写回。上次读取失败时，下一次投放先重试，再合并新路径。
    private func restoreSnapshot() {
        restorePending = true
        do {
            // 明确目录标记，避免恢复时查询原件，暂时离线的路径也应保留。
            let urls = try snapshot.load().compactMap { path -> URL? in
                guard path.hasPrefix("/"), !path.hasPrefix("//"), !path.contains("\0") else { return nil }
                return URL(fileURLWithPath: path, isDirectory: path.hasSuffix("/"))
            }
            files = FileDragHandle.localURLs(urls)
            restorePending = false
            snapshotWarning = nil
        } catch {
            snapshotWarning = "无法读取上次的文件列表，请稍后重新拖入"
        }
    }

    private func syncSnapshot(discarding: Bool = false) {
        let paths: [String] = options.restoreOnLaunch && !discarding ? files.map { url in
            let path = url.path
            return url.hasDirectoryPath && !path.hasSuffix("/") ? path + "/" : path
        } : []
        do {
            try snapshot.save(paths)
            snapshotWarning = nil
        } catch {
            snapshotWarning = paths.isEmpty ? "未能删除本机保存的文件路径" : "文件列表保存失败，下次启动时可能缺少最新更改"
        }
    }

    @discardableResult
    func discardRestoredContent() -> Bool {
        syncSnapshot(discarding: true)
        guard snapshotWarning == nil else { return false }
        clear()
        return true
    }

    func connect(to host: any ModuleHost) { self.host = host }
    func makeCompactLeadingView() -> AnyView? {
        AnyView(CompactSummary(model: self, title: "文件") { "\($0.files.count) 项" })
    }
    func makeExpandedView() -> AnyView { AnyView(FileShelfView(model: self)) }
    func makeSettingsView() -> AnyView { AnyView(FileShelfSettings(model: self)) }
    func restoreDefaults() { options = store.initial }

    func receiveFiles(_ urls: [URL]) -> Bool {
        let incoming = FileDragHandle.localURLs(urls)
        guard !incoming.isEmpty else { return false }
        if restorePending { restoreSnapshot() }
        guard !restorePending else {
            // 本轮投放结束后，面板才能展开显示错误。
            Task { [weak self] in self?.host?.reveal(for: .seconds(4)) }
            return false
        }
        cancelClear()
        // 只规范化新地址。大批量重复投放时无需再次转换整份列表。
        let paths = Set(incoming.map(\.path))
        if !files.starts(with: incoming) {
            files = incoming + files.filter { !paths.contains($0.path) }
        }
        if let unavailable, paths.contains(unavailable.path) { self.unavailable = nil }
        // 重投的路径可能已经排在最前，仍然需要从其他组切回第一组。
        if page != 0 { page = 0 }
        return true
    }

    func movePage(forward: Bool) {
        guard pageCount > 1 else { return }
        cancelClear()
        page = (page + (forward ? 1 : pageCount - 1)) % pageCount
    }

    func remove(_ urls: [URL]) {
        let paths = Set(urls.map(\.path))
        guard !paths.isEmpty else { return }
        cancelClear()
        files.removeAll { paths.contains($0.path) }
        if let unavailable, paths.contains(unavailable.path) { self.unavailable = nil }
        if page >= pageCount { page = max(0, pageCount - 1) }
    }

    // 在卡片内确认，不让悬停面板弹出抢键盘焦点的对话框。
    func requestClear() {
        guard files.count > 1 else { return }
        confirmingClear = true
    }

    func cancelClear() {
        if confirmingClear { confirmingClear = false }
    }

    func confirmClear() {
        guard confirmingClear else { return }
        clear()
    }

    func clear() {
        cancelClear()
        restorePending = false
        files.removeAll()
        unavailable = nil
        page = 0
    }

    func finishDrag(_ urls: [URL], copied: Bool) {
        cancelClear()
        guard copied else { return }
        if options.removeAfterDrag {
            remove(urls)
        } else if let unavailable, urls.contains(unavailable) {
            self.unavailable = nil
        }
    }

    /// 批量拖出失败时定位首个不可用项，交由用户决定重新连接卷、移除或重投。
    func reportMissingFile(_ url: URL) {
        guard let index = files.firstIndex(where: { $0.path == url.path }) else { return }
        cancelClear()
        unavailable = files[index]
        page = index / pageSize
    }

    func showInFinder(_ url: URL) {
        guard FileManager.default.fileExists(atPath: url.path) else {
            reportMissingFile(url)
            return
        }
        if unavailable == url { unavailable = nil }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func chooseFiles() {
        if let chooser { chooser.makeKeyAndOrderFront(nil); return }
        let panel = NSOpenPanel()
        panel.title = "添加到文件中转"
        panel.prompt = "添加"
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.resolvesAliases = false
        self.chooser = panel
        NSApp.activate()
        panel.begin { [weak self, weak panel] response in
            guard let self, let panel, self.chooser === panel else { return }
            self.chooser = nil
            if response == .OK { self.acceptSelection(panel.urls) }
        }
    }

    /// 从菜单栏唤起文件选择器时岛可能已收起，选择成功后给出短暂反馈。
    func acceptSelection(_ urls: [URL]) {
        if receiveFiles(urls) { host?.reveal(for: .seconds(3)) }
    }

    func panelVisibilityDidChange(isVisible: Bool) {
        if !isVisible { cancelClear() }
    }

    func activationDidChange(isActive: Bool) {
        guard !isActive else { return }
        cancelClear()
        let panel = chooser
        chooser = nil
        panel?.cancel(nil)
    }
}

struct FileShelfSettings: View {
    @ObservedObject var model: FileShelfModule

    var body: some View {
        PreferenceGroup("中转列表") {
            PreferenceRow {
                PreferenceToggle("显示所在文件夹", isOn: $model.options.showsFolder)
            }
            Divider()
            PreferenceRow {
                PreferenceToggle("拖出成功后移出列表", isOn: $model.options.removeAfterDrag)
            }
            Divider()
            PreferenceRow {
                PreferenceToggle("启动时恢复文件列表", isOn: $model.options.restoreOnLaunch)
            }
        }
        if let warning = model.snapshotWarning {
            Text(warning).font(.callout).foregroundStyle(.orange)
        }
        Text(model.transferHelp)
            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        Text("开启后，文件路径以明文保存在这台 Mac 上。关闭后删除已保存的路径，当前列表可用到退出应用。")
            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}
