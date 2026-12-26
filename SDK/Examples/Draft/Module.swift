import NotchBaseSDK
import SwiftUI

/// 模块只在用户点击「保存」时写入便笺。未保存的文字只留在编辑器里。
@MainActor
final class DraftModule: HostedModule, ModuleActionProviding, ConfigurableModule, FileDropReceiving,
                         PageExitObserving, ModuleWithTemporaryWork, ShelfRestoring, ObservableObject {
    let id = "org.example.draft"
    let title = "便笺草稿"
    let icon = "note.text"
    let summary = "编辑一条本机便笺，试用关闭提示与移除清理"
    let resetDescription = "将隐藏便笺预览，保留已保存的文字。"
    let removalDescription = "将删除本机保存的便笺。"
    var editorCloseWarning: String? { changed ? "便笺还有未保存的更改。" : nil }
    var disableWarning: String? { editorCloseWarning }
    var quitWarning: String? { editorCloseWarning }
    var replacementWarning: String? {
        attachment == nil ? nil : "请在便笺卡片上移除临时附件后重试。原文件会保留。"
    }
    private weak var host: (any ModuleHost)?
    private let snapshot = ShelfSnapshot("org.example.draft")
    private let settings = ModuleSettingsStore("org.example.draft", initial: false, defaults: .standard)
    @Published private var showsPreview: Bool { didSet { settings.save(showsPreview) } }
    @Published private var note = ""
    @Published private var attachment: URL?
    @Published private var feedback: String?
    private var changed = false

    init() { showsPreview = settings.load() }

    func connect(to host: any ModuleHost) { self.host = host }

    func activationDidChange(isActive: Bool) {
        changed = false
        feedback = nil
        note = ""
        guard isActive else { return }
        restoreNote()
    }

    @discardableResult
    private func restoreNote() -> Bool {
        do { note = try snapshot.load().first ?? ""; return true }
        catch { feedback = "读取便笺失败，请重试"; return false }
    }

    // 停用保留附件，退出时释放。保存便笺时不写入文件路径。
    func receiveFiles(_ urls: [URL]) -> Bool {
        guard urls.count == 1, let file = FileDragHandle.localURLs(urls).first else { return false }
        attachment = file
        feedback = "可拖出附件"
        return true
    }

    func pageDidClose() { feedback = nil }

    func discardRestoredContent() -> Bool {
        do { try snapshot.save([]) }
        catch { feedback = "删除便笺失败"; return false }
        note = ""
        return true
    }

    func makeSettingsView() -> AnyView {
        AnyView(Toggle("显示便笺预览", isOn: Binding(get: { self.showsPreview }, set: { self.showsPreview = $0 })))
    }
    func restoreDefaults() { showsPreview = settings.initial }
    func makeExpandedView() -> AnyView { AnyView(Card(model: self)) }

    var moduleActions: [ModuleAction] {
        let edit = ModuleAction(id: "edit", title: "编辑便笺", icon: "pencil") { [weak self] in
            // 读取失败时保留旧文件，用户再次点击编辑时重试。
            guard let self, restoreNote() else { return }
            let editor = Editor(model: self, text: note)
            _ = host?.presentEditor(title: "编辑便笺", content: AnyView(editor))
        }
        guard attachment != nil else { return [edit] }
        return [edit, ModuleAction(id: "remove-attachment", title: "移除附件", icon: "paperclip") { [weak self] in
            self?.attachment = nil
            self?.feedback = "已移除附件"
        }]
    }

    private struct Card: View {
        @ObservedObject var model: DraftModule
        @Environment(ModuleAction.perform) private var perform
        var body: some View {
            VStack(alignment: .leading) {
                HStack {
                    Text(model.feedback ?? (model.showsPreview ? model.note : "\(model.note.count) 个字符"))
                        .lineLimit(1).privacySensitive()
                    Spacer()
                    Button("编辑便笺") { _ = perform("edit") }
                }
                if let attachment = model.attachment {
                    HStack {
                        Label(attachment.lastPathComponent, systemImage: "paperclip")
                            .lineLimit(1).padding(6).privacySensitive()
                            .overlay(FileDragHandle(urls: [attachment], onCompletion: { _, copied in
                                model.feedback = copied ? "已复制附件" : "已取消拖出"
                            }, onMissingFile: { _ in model.feedback = "找不到附件，请重新拖入" }))
                        Button("移除附件") { _ = perform("remove-attachment") }
                    }
                }
            }
        }
    }

    private struct Editor: View {
        @ObservedObject var model: DraftModule
        @State var text: String
        @State private var failed = false

        var body: some View {
            VStack(alignment: .leading) {
                TextField("便笺内容", text: Binding(get: { text }, set: { value in
                    text = value
                    model.changed = !value.utf8.elementsEqual(model.note.utf8)
                }))
                Text("保存后，便笺会以明文留在这台 Mac 上。").font(.callout)
                if failed { Text("保存失败，请继续编辑并重试。").foregroundStyle(.orange) }
                Button("保存") {
                    do { try model.snapshot.save(text.isEmpty ? [] : [text]) }
                    catch { failed = true; return }
                    model.note = text
                    model.changed = false
                    model.feedback = "已保存"
                    model.host?.dismissEditor()
                    model.host?.reveal(for: .seconds(3))
                }
                .keyboardShortcut("s", modifiers: .command)
            }
            .onDisappear { model.changed = false }
        }
    }
}
