import AppKit
import SwiftUI

/// 临时文字仅由用户投放或编辑产生。偏好与内容分开，剪贴板仅在执行复制时写入。
@MainActor
final class TextShelfModule: ModuleWithTemporaryWork, TextDropReceiving, ConfigurableModule, HostedModule, ModuleActionProviding, ObservableObject {
    let id = "text-shelf"
    let title = "文字暂存"
    let icon = "text.quote"
    let summary = "拖入或手动输入文字，按需复制，停用后清空"
    let isEnabledByDefault = false
    var disableWarning: String? {
        entries.isEmpty ? nil : "暂存的 \(entries.count) 段文字会被清空，未保存的编辑也将丢失。"
    }
    static let maxBytes = 64 * 1024

    struct Options: Codable, Equatable {
        enum Capacity: Int, Codable, CaseIterable { case small = 6, normal = 12, large = 24 }
        var capacity: Capacity = .normal
        var showsPreview = true
    }

    struct Entry: Identifiable {
        let id: UUID
        let text: String
        let preview: String
        let characterCount: Int

        init(id: UUID, text: String) {
            self.id = id
            self.text = text
            preview = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(96))
            characterCount = text.count
        }
    }

    private let store: ModuleSettingsStore<Options>
    private let writeText: @MainActor (String) -> Bool
    private weak var host: (any ModuleHost)?
    private(set) var sessionID: UUID?
    private var requestedID: UUID?
    private var feedbackTask: Task<Void, Never>?
    private let pageSize = 3

    @Published var options: Options {
        // 缩小容量不会在设置窗口里立即删除用户内容。再次添加新文字时执行上限。
        didSet { if options != oldValue { store.save(options) } }
    }
    @Published private(set) var entries: [Entry] = []
    @Published private(set) var page = 0
    @Published private(set) var feedback: String?

    var editingID: UUID? { requestedID ?? entries.first?.id }
    var pageCount: Int { (entries.count + pageSize - 1) / pageSize }
    var visibleEntries: ArraySlice<Entry> { entries.dropFirst(page * pageSize).prefix(pageSize) }

    init(defaults: UserDefaults = .standard, writeText: @escaping @MainActor (String) -> Bool = { text in
        let board = NSPasteboard.general
        board.clearContents()
        return board.setString(text, forType: .string)
    }) {
        let store = ModuleSettingsStore(id, initial: Options(), defaults: defaults)
        self.store = store
        options = store.load()
        self.writeText = writeText
    }

    func connect(to host: any ModuleHost) { self.host = host }
    func makeExpandedView() -> AnyView { AnyView(TextShelfCard(model: self)) }
    func makeSettingsView() -> AnyView { AnyView(TextShelfSettings(model: self)) }
    func restoreDefaults() { options = store.initial }

    func activationDidChange(isActive: Bool) {
        if isActive {
            if sessionID == nil { sessionID = UUID() }
        } else {
            sessionID = nil
            requestedID = nil
            clear()
            host?.dismissEditor()
        }
    }

    func panelVisibilityDidChange(isVisible: Bool) {
        if !isVisible { clearFeedback() }
    }

    static func accepts(_ text: String) -> Bool {
        text.utf8.count <= maxBytes && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func receiveText(_ text: String) -> Bool { insert(text, replacing: nil) }

    private func insert(_ text: String, replacing id: UUID?) -> Bool {
        guard sessionID != nil, Self.accepts(text) else { return false }
        var next = entries
        if let id {
            guard let index = next.firstIndex(where: { $0.id == id }) else { return false }
            next.remove(at: index)
        }
        // Swift 字符串相等会合并不同的 Unicode 编码。代码片段须逐字节比较并保留缩进与换行。
        let identical = next.firstIndex { $0.text.utf8.elementsEqual(text.utf8) }
        let item = identical.map { next.remove(at: $0) } ?? Entry(id: id ?? UUID(), text: text)
        next.insert(item, at: 0)
        let removed = next.count - options.capacity.rawValue
        if id == nil && identical == nil && removed > 0 {
            next.removeLast(removed)
            showFeedback("已移除最早 \(removed) 段")
        } else {
            clearFeedback()
        }
        entries = next
        page = 0
        return true
    }

    func movePage(forward: Bool) {
        guard pageCount > 1 else { return }
        page = (page + (forward ? 1 : pageCount - 1)) % pageCount
        clearFeedback()
    }

    func remove(_ id: UUID) {
        entries.removeAll { $0.id == id }
        page = min(page, max(0, pageCount - 1))
        clearFeedback()
    }

    func clear() {
        entries.removeAll()
        page = 0
        clearFeedback()
    }

    @discardableResult
    func copy(_ id: UUID) -> Bool {
        guard let entry = entries.first(where: { $0.id == id }) else { return false }
        let success = writeText(entry.text)
        showFeedback(success ? "已复制" : "复制失败，请重试")
        return success
    }

    private func showFeedback(_ message: String) {
        feedbackTask?.cancel()
        feedback = message
        feedbackTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            self?.clearFeedback()
        }
    }

    private func clearFeedback() {
        feedbackTask?.cancel()
        feedbackTask = nil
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
        if !perform(id == nil ? "new" : "edit") { showFeedback("编辑器不可用") }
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

    /// 停用后重新启用，旧窗口的延迟回调也不能把已清空的内容写回。
    func saveDraft(_ text: String, replacing id: UUID?, in session: UUID) -> Bool {
        guard sessionID == session, insert(text, replacing: id) else { return false }
        host?.dismissEditor()
        host?.reveal(for: .seconds(3))
        return true
    }

    func cancelDraft(in session: UUID) {
        if sessionID == session { host?.dismissEditor() }
    }
}

private struct TextShelfCard: View {
    @ObservedObject var model: TextShelfModule
    @Environment(\.performModuleAction) private var perform
    @State private var confirmingClear = false

    var body: some View {
        VStack(spacing: 6) {
            if model.entries.isEmpty {
                HStack(spacing: 10) {
                    Image(systemName: "text.quote").font(.title3).foregroundStyle(.mint)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("拖入选中的文字").font(.system(size: 12, weight: .medium))
                        Text(model.feedback ?? "停用或退出后清空").font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                    Spacer()
                    NotchButton(title: "新建") { model.requestEditor(for: nil, perform: perform) }
                }
                .padding(.horizontal, 12).frame(minHeight: 62)
                .background(.mint.opacity(0.055), in: RoundedRectangle(cornerRadius: 10))
            } else {
                ForEach(model.visibleEntries) { entry in
                    row(entry)
                }
                footer
            }
        }
        .animateChange(.layout, for: model.visibleEntries.map(\.id))
        .animateChange(.feedback, for: model.feedback)
        .animateChange(.feedback, for: confirmingClear)
        .onChange(of: model.visibleEntries.map(\.id)) { confirmingClear = false }
    }

    private func row(_ entry: TextShelfModule.Entry) -> some View {
        let number = (model.entries.firstIndex { $0.id == entry.id } ?? 0) + 1
        let name = "第 \(number) 段"
        return HStack(spacing: 6) {
            if model.options.showsPreview {
                Text(verbatim: entry.preview)
                    .font(.system(size: 11, design: .monospaced))
                    .lineLimit(1).privacySensitive()
            } else {
                Text("\(name) · \(entry.characterCount) 字符").font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            IconButton(systemName: "pencil", accessibilityLabel: "编辑" + name) {
                model.requestEditor(for: entry.id, perform: perform)
            }
            IconButton(systemName: "doc.on.doc", accessibilityLabel: "复制" + name) { model.copy(entry.id) }
            IconButton(systemName: "xmark", accessibilityLabel: "移除" + name) { model.remove(entry.id) }
        }
        .padding(.horizontal, 8).frame(height: 35)
        .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 9))
    }

    private var footer: some View {
        HStack(spacing: 6) {
            if confirmingClear {
                Text("清空全部 \(model.entries.count) 段文字？")
                Spacer()
                Button("取消") { confirmingClear = false }
                Button("确认清空") { model.clear() }.foregroundStyle(.orange)
            } else {
                IconButton(systemName: "plus", accessibilityLabel: "新建文字") {
                    model.requestEditor(for: nil, perform: perform)
                }
                Text(model.feedback ?? "\(model.entries.count) 段").foregroundStyle(.secondary)
                Spacer(minLength: 0)
                if model.pageCount > 1 {
                    IconButton(systemName: "chevron.left", accessibilityLabel: "上一组文字") {
                        model.movePage(forward: false)
                    }
                    Text("\(model.page + 1) / \(model.pageCount)").monospacedDigit()
                    IconButton(systemName: "chevron.right", accessibilityLabel: "下一组文字") {
                        model.movePage(forward: true)
                    }
                }
                Button("清空列表") { confirmingClear = true }.foregroundStyle(.secondary)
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
        }
        if model.entries.count > model.options.capacity.rawValue {
            Text("现有 \(model.entries.count) 段。下次新增时仅保留最近 \(model.options.capacity.rawValue) 段。")
                .font(.callout).foregroundStyle(.orange)
        }
        Text("每段最多 64 KiB。超出数量时移除最早的文字。仅复制时写入剪贴板，停用模块或退出应用会清空列表。")
            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}

private struct TextShelfEditor: View {
    @ObservedObject var model: TextShelfModule
    let sessionID: UUID
    let originalID: UUID?
    @State private var text: String
    @FocusState private var focused: Bool

    init(model: TextShelfModule, sessionID: UUID, source: TextShelfModule.Entry?) {
        self.model = model
        self.sessionID = sessionID
        originalID = source?.id
        _text = State(initialValue: source?.text ?? "")
    }

    var body: some View {
        let missing = originalID != nil && !model.entries.contains(where: { $0.id == originalID })
        let oversized = text.utf8.count > TextShelfModule.maxBytes
        VStack(alignment: .leading, spacing: 12) {
            TextEditor(text: $text)
                .font(.system(size: 13, design: .monospaced))
                .autocorrectionDisabled()
                .focused($focused)
                .frame(minHeight: 110, idealHeight: 200, maxHeight: 360)
                .accessibilityLabel("暂存文字")
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.secondary.opacity(0.25)))
            HStack {
                if oversized {
                    Text("每段最多 64 KiB").foregroundStyle(.orange)
                } else if missing {
                    Text("原文字已移除").foregroundStyle(.secondary)
                } else {
                    Text("\(text.count) 字符").foregroundStyle(.secondary)
                }
                Spacer()
                Button("取消") { model.cancelDraft(in: sessionID) }
                Button(missing ? "另存为新段" : "保存") {
                    _ = model.saveDraft(text, replacing: missing ? nil : originalID, in: sessionID)
                }
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(!TextShelfModule.accepts(text))
            }
        }
        .frame(idealWidth: 420)
        .onAppear { focused = true }
    }
}
