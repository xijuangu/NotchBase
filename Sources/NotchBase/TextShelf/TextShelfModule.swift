import AppKit
import SwiftUI
#if canImport(NotchBaseSDK)
import NotchBaseSDK
#endif

/// 临时文字仅由用户投放或编辑产生。偏好与内容分开，剪贴板仅在执行复制时写入。
@MainActor
final class TextShelfModule: ModuleWithTemporaryWork, ShelfRestoring, PageExitObserving, TextDropReceiving, ConfigurableModule, AdaptiveCardModule, HostedModule, ModuleActionProviding, ObservableObject {
    let id = "dev.notchbase.text-shelf"
    let title = "文字暂存"
    let icon = "text.quote"
    let summary = "拖入或输入文字，点击任意一行复制原文"
    let isEnabledByDefault = false
    let resetDescription = "将开启「启动时恢复暂存文字」，原文会以明文保存在这台 Mac 上。"
    let removalDescription = "将清空暂存列表和本机保存的文字。"
    var disableWarning: String? {
        var warnings: [String] = []
        if let snapshotWarning { warnings.append(snapshotWarning + "。") }
        if !options.restoreOnLaunch && !entries.isEmpty { warnings.append("暂存的 \(entries.count) 段文字将被清空。") }
        if pendingDraft { warnings.append("未保存的文字将丢失。") }
        return warnings.isEmpty ? nil : warnings.joined()
    }
    var quitWarning: String? { disableWarning }
    var editorCloseWarning: String? { pendingDraft ? "关闭后，未保存的文字将丢失。" : nil }
    static let maxBytes = 64 * 1024

    struct Options: Codable, Equatable {
        enum Capacity: Int, Codable, CaseIterable { case small = 6, normal = 12, large = 24 }
        var capacity: Capacity = .normal
        var showsPreview = true
        var restoreOnLaunch = true

        init() {}

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            capacity = (try? values.decode(Capacity.self, forKey: .capacity)) ?? .normal
            showsPreview = (try? values.decode(Bool.self, forKey: .showsPreview)) ?? true
            restoreOnLaunch = (try? values.decode(Bool.self, forKey: .restoreOnLaunch)) ?? true
        }
    }

    struct Entry: Identifiable {
        let id: UUID
        let text: String
        let preview: String
        let characterCount: Int

        init(id: UUID, text: String) {
            self.id = id
            self.text = text
            let start = text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(96)
            preview = start.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
            characterCount = text.count
        }
    }

    private let store: ModuleSettingsStore<Options>
    private let snapshot: ShelfSnapshot
    private var restorePending = false
    private let writeText: @MainActor (String) -> Bool
    private weak var host: (any ModuleHost)?
    private(set) var sessionID: UUID?
    private var requestedID: UUID?
    private var feedbackTask: Task<Void, Never>?
    private var pendingDraft = false
    private var previous: (entries: [Entry], page: Int)?
    private(set) var copiedID: UUID?
    var canUndo: Bool { previous != nil }
    fileprivate let pageSize = 3

    @Published var options: Options {
        // 缩小容量不会在设置窗口里立即删除用户内容。再次添加新文字时执行上限。
        didSet {
            guard options != oldValue else { return }
            store.save(options)
            if options.restoreOnLaunch != oldValue.restoreOnLaunch {
                restorePending = false
                syncSnapshot()
            }
        }
    }
    @Published private(set) var snapshotWarning: String?
    @Published private(set) var entries: [Entry] = [] {
        // 仅同步使用中的列表。启动时先恢复再创建会话，停用时先结束会话再释放内存。
        didSet { if sessionID != nil && options.restoreOnLaunch && !restorePending { syncSnapshot() } }
    }
    @Published private(set) var page = 0
    @Published private(set) var feedback: String?

    var editingID: UUID? { requestedID ?? entries.first?.id }
    var pageCount: Int { (entries.count + pageSize - 1) / pageSize }
    var visibleEntries: ArraySlice<Entry> { entries.dropFirst(page * pageSize).prefix(pageSize) }

    init(defaults: UserDefaults = .standard, snapshot: ShelfSnapshot = ShelfSnapshot("text"),
         writeText: @escaping @MainActor (String) -> Bool = { text in
        let board = NSPasteboard.general
        board.clearContents()
        return board.setString(text, forType: .string)
    }) {
        // 两种安装来源都沿用原有偏好键，列表单独保存在 text.plist。
        let store = ModuleSettingsStore("text-shelf", initial: Options(), defaults: defaults)
        self.store = store
        self.snapshot = snapshot
        options = store.load()
        self.writeText = writeText
    }

    func connect(to host: any ModuleHost) { self.host = host }
    func makeCompactLeadingView() -> AnyView? {
        AnyView(CompactSummary(model: self, title: "文字") { "\($0.entries.count) 段" })
    }
    func makeExpandedView() -> AnyView { AnyView(TextShelfCard(model: self)) }
    func makeSettingsView() -> AnyView { AnyView(TextShelfSettings(model: self)) }
    func restoreDefaults() { options = store.initial }

    private func syncSnapshot(discarding: Bool = false) {
        let texts = options.restoreOnLaunch && !discarding ? entries.map(\.text) : []
        do {
            try snapshot.save(texts)
            snapshotWarning = nil
        } catch {
            snapshotWarning = texts.isEmpty ? "未能删除本机保存的文字" : "暂存文字保存失败，下次启动时可能缺少最新更改"
        }
    }

    private func restoreSnapshot() {
        // 首次启用与失败重试都先读完旧列表，再允许写回。
        restorePending = true
        do {
            var seen = Set<Data>()
            var restored: [Entry] = []
            for text in try snapshot.load() {
                guard Self.accepts(text), seen.insert(Data(text.utf8)).inserted else { continue }
                restored.append(Entry(id: UUID(), text: text))
                if restored.count == Options.Capacity.large.rawValue { break }
            }
            applySnapshot(restored)
        } catch {
            snapshotWarning = "读取上次暂存的文字失败，请稍后重试"
        }
    }

    // 恢复与编辑器保存都已有完整的本机副本。更新内存时不再写第二次。
    private func applySnapshot(_ saved: [Entry]) {
        restorePending = true
        entries = saved
        restorePending = false
        snapshotWarning = nil
    }

    @discardableResult
    func discardRestoredContent() -> Bool {
        syncSnapshot(discarding: true)
        guard snapshotWarning == nil else { return false }
        clear()
        return true
    }

    func activationDidChange(isActive: Bool) {
        if isActive {
            guard sessionID == nil else { return }
            if options.restoreOnLaunch { restoreSnapshot() }
            sessionID = UUID()
        } else {
            sessionID = nil
            pendingDraft = false
            requestedID = nil
            clear()
            host?.dismissEditor()
        }
    }

    func pageDidClose() { clearFeedback() }

    static func accepts(_ text: String) -> Bool {
        text.utf8.count <= maxBytes && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func receiveText(_ text: String) -> Bool {
        let accepted = insert(text, replacing: nil)
        if !accepted && restorePending {
            Task { [weak self] in self?.host?.reveal(for: .seconds(4)) }
        }
        return accepted
    }

    private func insert(_ text: String, replacing id: UUID?, fromEditor: Bool = false) -> Bool {
        guard sessionID != nil, Self.accepts(text) else { return false }
        if restorePending { restoreSnapshot() }
        guard !restorePending else { return false }
        var next = entries
        if let id {
            guard let index = next.firstIndex(where: { $0.id == id }) else { return false }
            next.remove(at: index)
        }
        // Swift 字符串相等会合并不同的 Unicode 编码。代码片段须逐字节比较并保留缩进与换行。
        let identical = next.firstIndex { $0.text.utf8.elementsEqual(text.utf8) }
        let item = identical.map { next.remove(at: $0) } ?? Entry(id: id ?? UUID(), text: text)
        next.insert(item, at: 0)
        let removed = id == nil && identical == nil ? max(0, next.count - options.capacity.rawValue) : 0
        if removed > 0 { next.removeLast(removed) }

        // 编辑器可以留在原处重试。先写入新列表，失败时保留原行、页码和撤销机会。
        let saveFirst = fromEditor && options.restoreOnLaunch
        if saveFirst {
            do { try snapshot.save(next.map(\.text)) }
            catch { return false }
        }
        if removed > 0 {
            showFeedback("已替换最早的 \(removed) 段", undoable: true)
        } else if id != nil && identical != nil {
            showFeedback("已合并重复文字", undoable: true)
        } else {
            clearFeedback()
        }
        if saveFirst { applySnapshot(next) }
        else { entries = next }
        page = 0
        return true
    }

    func movePage(forward: Bool) {
        guard pageCount > 1 else { return }
        page = (page + (forward ? 1 : pageCount - 1)) % pageCount
        clearFeedback()
    }

    func remove(_ id: UUID) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        showFeedback("已移除一段", undoable: true)
        entries.remove(at: index)
        page = min(page, max(0, pageCount - 1))
    }

    /// 仅在短暂反馈期间允许撤销上次移除、合并或容量替换。离开当前页、清空或停用即丢弃。
    func undoChange() {
        guard sessionID != nil, let previous else { return }
        entries = previous.entries
        page = previous.page
        clearFeedback()
    }

    func clear() {
        restorePending = false
        entries.removeAll()
        page = 0
        clearFeedback()
    }

    @discardableResult
    func copy(_ id: UUID) -> Bool {
        guard let entry = entries.first(where: { $0.id == id }) else { return false }
        let success = writeText(entry.text)
        showFeedback(success ? "已复制" : "复制失败，请重试", copied: success ? id : nil)
        return success
    }

    private func showFeedback(_ message: String, copied: UUID? = nil, undoable: Bool = false) {
        feedbackTask?.cancel()
        previous = undoable ? (entries, page) : nil
        copiedID = copied
        feedback = message
        feedbackTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(undoable ? 5 : 2))
            guard !Task.isCancelled else { return }
            self?.clearFeedback()
        }
    }

    private func clearFeedback() {
        feedbackTask?.cancel()
        feedbackTask = nil
        previous = nil
        copiedID = nil
        if feedback != nil { feedback = nil }
    }

    var moduleActions: [ModuleAction] {
        var actions = [ModuleAction(id: "new", title: "新建文字…", icon: "square.and.pencil") { [weak self] in
            self?.openEditor(for: nil)
        }]
        if !entries.isEmpty {
            actions.append(ModuleAction(id: "edit", title: "编辑最新一段…", icon: "pencil") { [weak self] in
                guard let self, let id = editingID else { return }
                openEditor(for: id)
            })
            actions.append(ModuleAction(id: "copy", title: "复制最新一段", icon: "doc.on.doc") { [weak self] in
                guard let self, let id = entries.first?.id else { return }
                copy(id)
                host?.reveal(for: .seconds(2))
            })
        }
        return actions
    }

    /// 卡片与菜单共用同一显式授权入口。只有同步调用期间，编辑才指向指定的行。
    func requestEditor(for id: UUID?, perform: @MainActor (String) -> Bool) {
        guard sessionID != nil else { return }
        if let id, !entries.contains(where: { $0.id == id }) { return }
        requestedID = id
        defer { requestedID = nil }
        if !perform(id == nil ? "new" : "edit") { showFeedback("暂时无法打开编辑器，请稍后再试") }
    }

    private func openEditor(for id: UUID?) {
        guard let sessionID, let host else { return }
        let source = entries.first { $0.id == id }
        guard id == nil || source != nil else { return }
        let editor = TextShelfEditor(model: self, sessionID: sessionID, source: source)
        let title = source == nil ? "新建文字" : "编辑文字"
        if !host.presentEditor(title: title, content: AnyView(editor)) {
            showFeedback("请先完成当前编辑")
        }
    }

    func updateDraft(pending: Bool, in session: UUID) {
        if sessionID == session { pendingDraft = pending }
    }

    /// 停用后重新启用，旧窗口的延迟回调也不能把已清空的内容写回。
    func saveDraft(_ text: String, replacing id: UUID?, in session: UUID) -> Bool {
        guard sessionID == session, insert(text, replacing: id, fromEditor: true) else { return false }
        pendingDraft = false
        host?.dismissEditor()
        host?.reveal(for: .seconds(canUndo ? 5 : 3))
        return true
    }

    func cancelDraft(in session: UUID) {
        guard sessionID == session else { return }
        pendingDraft = false
        host?.dismissEditor()
    }
}

private struct TextShelfCard: View {
    @ObservedObject var model: TextShelfModule
    @Environment(ModuleAction.perform) private var perform
    @State private var confirmingClear = false

    var body: some View {
        VStack(spacing: 5) {
            if model.entries.isEmpty {
                HStack(spacing: 10) {
                    Image(systemName: "text.quote").font(.system(size: 16, weight: .medium)).foregroundStyle(.mint)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("拖入选中的文字").font(.system(size: 12, weight: .medium))
                        Text(model.feedback ?? (model.options.restoreOnLaunch ? "保存原文，下次启动时恢复" : "停用模块或退出应用时清空"))
                            .font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if model.canUndo {
                        NotchButton(title: "撤销移除", action: model.undoChange)
                    } else {
                        NotchButton(title: "新建") { model.requestEditor(for: nil, perform: perform) }
                    }
                }
                .padding(.horizontal, 12).frame(minHeight: 58)
                .background(.mint.opacity(0.045), in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(.mint.opacity(0.32), style: StrokeStyle(dash: [5, 4])))
            } else {
                CardPageRows(slots: min(model.entries.count, model.pageSize)) {
                    ForEach(model.visibleEntries) { entry in
                        row(entry).transition(.asymmetric(insertion: .opacity, removal: .identity))
                    }
                }
                footer
            }
            if let warning = model.snapshotWarning {
                Label(warning, systemImage: "exclamationmark.triangle")
                    .font(.system(size: 11)).foregroundStyle(.orange)
            }
        }
        .animateChange(.layout, for: model.visibleEntries.map(\.id))
        .animateChange(.feedback, for: model.feedback)
        .animateChange(.feedback, for: confirmingClear)
        .onChange(of: model.visibleEntries.map(\.id)) { confirmingClear = false }
        .onDisappear { confirmingClear = false }
    }

    private func row(_ entry: TextShelfModule.Entry) -> some View {
        let number = (model.entries.firstIndex { $0.id == entry.id } ?? 0) + 1
        let name = "第 \(number) 段"
        let copied = model.copiedID == entry.id
        return HStack(spacing: 6) {
            Button { model.copy(entry.id) } label: {
                HStack(spacing: 8) {
                    if model.options.showsPreview {
                        Text(verbatim: entry.preview).font(.system(size: 11, design: .monospaced))
                            .lineLimit(1).privacySensitive()
                        Spacer(minLength: 0)
                        Text("\(entry.characterCount) 字符").font(.system(size: 10))
                            .monospacedDigit().foregroundStyle(.secondary).fixedSize()
                    } else {
                        Text("\(name) · \(entry.characterCount) 字符").font(.system(size: 11)).foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                    }
                    Image(systemName: copied ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 12, weight: .medium)).frame(width: 24, height: 24)
                        .foregroundStyle(copied ? Color.mint : .white.opacity(0.75))
                }
                .frame(height: 35).contentShape(Rectangle())
            }
            .buttonStyle(IslandPressStyle()).help("复制" + name)
            .accessibilityLabel(copied ? "已复制" + name : "复制" + name)
            .accessibilityValue(model.options.showsPreview ? entry.preview : "\(entry.characterCount) 字符")
            Menu {
                Button("编辑…") { model.requestEditor(for: entry.id, perform: perform) }
                Button("移除") { model.remove(entry.id) }
            } label: {
                Image(systemName: "ellipsis").frame(width: 24, height: 24)
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width: 24, height: 24)
            .help("编辑或移除").accessibilityLabel(name + "的更多操作")
        }
        .padding(.horizontal, 8).frame(height: 35)
        .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 9))
    }

    private var footer: some View {
        HStack(spacing: 6) {
            if confirmingClear {
                Text("清空全部 \(model.entries.count) 段文字？")
                Spacer()
                Button("确认清空") { model.clear() }.foregroundStyle(.orange)
                Button("取消") { confirmingClear = false }.frame(minWidth: 48)
            } else {
                IconButton(systemName: "plus", accessibilityLabel: "新建文字") {
                    model.requestEditor(for: nil, perform: perform)
                }
                Text(model.feedback ?? "\(model.entries.count) 段").foregroundStyle(.secondary)
                if model.canUndo { Button("撤销", action: model.undoChange).foregroundStyle(.mint) }
                Spacer(minLength: 0)
                if model.pageCount > 1 {
                    CardPageControls(subject: "文字", page: model.page, count: model.pageCount, turn: model.movePage)
                }
                if model.entries.count > 1 {
                    Button("清空…") { confirmingClear = true }.foregroundStyle(.secondary).help("清空暂存的文字")
                }
            }
        }
        .frame(height: 24)
        .buttonStyle(IslandPressStyle())
        .font(.system(size: 11, weight: .medium))
        .lineLimit(1).minimumScaleFactor(0.85)
    }
}

private struct TextShelfSettings: View {
    @ObservedObject var model: TextShelfModule

    var body: some View {
        PreferenceGroup("暂存列表") {
            PreferenceRow {
                Text("保留最近")
                Spacer()
                Picker("保留最近", selection: $model.options.capacity) {
                    ForEach(TextShelfModule.Options.Capacity.allCases, id: \.self) {
                        Text("\($0.rawValue) 段").tag($0)
                    }
                }
                .labelsHidden().frame(width: 100)
            }
            Divider()
            PreferenceRow {
                PreferenceToggle("显示文字预览", isOn: $model.options.showsPreview)
            }
            Divider()
            PreferenceRow {
                PreferenceToggle("启动时恢复暂存文字", isOn: $model.options.restoreOnLaunch)
            }
        }
        if let warning = model.snapshotWarning {
            Text(warning).font(.callout).foregroundStyle(.orange)
        }
        if model.entries.count > model.options.capacity.rawValue {
            Text("现有 \(model.entries.count) 段。下次新增时仅保留最近 \(model.options.capacity.rawValue) 段。")
                .font(.callout).foregroundStyle(.orange)
        }
        Text("开启后，暂存文字以明文保存在这台 Mac 上。关闭后删除已保存的副本，当前列表会在停用模块或退出应用时清空。")
            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        Text("每段最多 64 KiB。列表满后，新增文字会替换最早的一段。")
            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}

private struct TextShelfEditor: View {
    @ObservedObject var model: TextShelfModule
    let sessionID: UUID
    let originalID: UUID?
    let originalText: String
    @State private var confirmDiscard = false
    @State private var saveFailed = false
    @State private var text: String
    @FocusState private var focused: Bool

    init(model: TextShelfModule, sessionID: UUID, source: TextShelfModule.Entry?) {
        self.model = model
        self.sessionID = sessionID
        originalID = source?.id
        originalText = source?.text ?? ""
        _text = State(initialValue: originalText)
    }

    var body: some View {
        let missing = originalID != nil && !model.entries.contains(where: { $0.id == originalID })
        let changed = !text.utf8.elementsEqual(originalText.utf8)
        let oversized = text.utf8.count > TextShelfModule.maxBytes
        VStack(alignment: .leading, spacing: 12) {
            TextEditor(text: $text)
                .font(.system(size: 13, design: .monospaced))
                .autocorrectionDisabled()
                .focused($focused)
                .frame(minHeight: 110, idealHeight: 200, maxHeight: 360)
                .accessibilityLabel("暂存文字")
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.secondary.opacity(0.25)))
            if let warning = model.snapshotWarning ?? (saveFailed ? "保存失败，请重试" : nil) {
                Label(warning, systemImage: "exclamationmark.triangle")
                    .font(.callout).foregroundStyle(.orange)
            }
            HStack {
                if oversized {
                    Text("每段最多 64 KiB").foregroundStyle(.orange)
                } else if missing {
                    Text("原来的文字已移除").foregroundStyle(.secondary)
                } else {
                    Text("\(text.count) 字符").foregroundStyle(.secondary)
                }
                Spacer()
                Button("取消") {
                    if changed { confirmDiscard = true }
                    else { model.cancelDraft(in: sessionID) }
                }
                .alert("放弃未保存的更改？", isPresented: $confirmDiscard) {
                    Button("继续编辑", role: .cancel) {}
                    Button("放弃更改", role: .destructive) { model.cancelDraft(in: sessionID) }
                }
                Button(missing ? "另存为新的一段" : "保存") {
                    saveFailed = !model.saveDraft(text, replacing: missing ? nil : originalID, in: sessionID)
                }
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(!TextShelfModule.accepts(text))
            }
        }
        .frame(idealWidth: 420)
        .onAppear { focused = true }
        .onChange(of: changed, initial: true) { model.updateDraft(pending: changed, in: sessionID) }
        .onDisappear { model.updateDraft(pending: false, in: sessionID) }
    }
}
