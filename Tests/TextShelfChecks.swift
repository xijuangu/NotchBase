import SwiftUI

private final class TextPreferences: UserDefaults {
    private(set) var storage: [String: Data] = [:]

    override func data(forKey key: String) -> Data? { storage[key] }
    override func set(_ value: Any?, forKey key: String) { storage[key] = value as? Data }
    override func removeObject(forKey key: String) { storage.removeValue(forKey: key) }
}

@MainActor
private final class ClipWriter {
    var writes: [String] = []
    var writable = true

    func write(_ value: String) -> Bool {
        guard writable else { return false }
        writes.append(value)
        return true
    }
}

@MainActor
private final class TextHost: ModuleHost {
    var titles: [String] = []
    var reveals: [Duration] = []
    var dismissals = 0
    var acceptsEditor = true

    func reveal(for duration: Duration) -> Bool {
        reveals.append(duration)
        return true
    }

    func presentEditor(title: String, content: AnyView) -> Bool {
        titles.append(title)
        return acceptsEditor
    }

    func dismissEditor() { dismissals += 1 }
}

@main
struct TextShelfChecks {
    @MainActor
    static func main() {
        let preferences = TextPreferences()
        let host = TextHost()
        let clipboard = ClipWriter()
        let shelf = TextShelfModule(defaults: preferences, writeText: clipboard.write)
        shelf.connect(to: host)
        let module: any NotchModule = shelf
        precondition(module.id == "text-shelf" && !module.isEnabledByDefault)
        precondition(module is any TextDropReceiving && !(module is any FileDropReceiving))
        precondition(!shelf.receiveText("停用时拒绝"))
        _ = shelf.makeExpandedView()
        _ = shelf.makeSettingsView()
        precondition(shelf.moduleActions.map(\.id) == ["new"])
        precondition(clipboard.writes.isEmpty && host.titles.isEmpty && preferences.storage.isEmpty)

        shelf.activationDidChange(isActive: true)
        let session = shelf.sessionID!
        precondition(shelf.disableWarning == nil && shelf.quitWarning == nil)
        shelf.updateDraft(pending: true, in: session)
        precondition(shelf.disableWarning != nil && shelf.quitWarning != nil)
        precondition(shelf.editorCloseWarning != nil)
        shelf.cancelDraft(in: UUID())
        precondition(shelf.disableWarning != nil)
        shelf.updateDraft(pending: false, in: session)
        precondition(shelf.editorCloseWarning == nil)
        precondition(shelf.disableWarning == nil)
        let snippet = "\n\tif let x = value {\r\n    print(x)\r\n}\n "
        precondition(!shelf.receiveText("") && !shelf.receiveText(" \t\r\n　"))
        let boundary = String(repeating: "é", count: TextShelfModule.maxBytes / 2)
        precondition(shelf.receiveText(boundary) && shelf.entries[0].preview.count <= 96)
        precondition(!shelf.receiveText(boundary + "a") && shelf.entries.count == 1)
        precondition(shelf.receiveText(snippet))
        let original = shelf.entries[0].id
        precondition(shelf.receiveText("é") && shelf.receiveText("e\u{301}"))
        precondition(shelf.entries.count == 4 && shelf.pageCount == 2)
        precondition(shelf.entries[0].text.utf8.elementsEqual("e\u{301}".utf8))
        shelf.movePage(forward: false)
        precondition(shelf.page == 1 && shelf.visibleEntries.count == 1)
        precondition(shelf.receiveText(snippet) && shelf.page == 0 && shelf.entries.count == 4)
        precondition(shelf.entries.first?.id == original && clipboard.writes.isEmpty)
        precondition(shelf.copy(original) && clipboard.writes[0].utf8.elementsEqual(snippet.utf8))
        precondition(shelf.copiedID == original && shelf.quitWarning != nil)
        clipboard.writable = false
        precondition(!shelf.copy(original) && clipboard.writes.count == 1 && shelf.entries.count == 4)
        precondition(shelf.feedback == "复制失败，请重试" && shelf.copiedID == nil)
        shelf.panelVisibilityDidChange(isVisible: false)
        precondition(shelf.feedback == nil && shelf.entries.count == 4)
        clipboard.writable = true
        shelf.moduleActions.first { $0.id == "copy" }?.action()
        precondition(clipboard.writes.count == 2 && clipboard.writes[1].utf8.elementsEqual(snippet.utf8))
        precondition(host.reveals == [.seconds(2)])
        precondition(preferences.storage.isEmpty)

        shelf.clear()
        precondition(shelf.receiveText(snippet))
        let only = shelf.entries[0].id
        shelf.remove(only)
        precondition(shelf.entries.isEmpty && shelf.canUndo)
        shelf.undoChange()
        precondition(shelf.entries[0].id == only && shelf.entries[0].text.utf8.elementsEqual(snippet.utf8))
        precondition(!shelf.canUndo && shelf.feedback == nil)
        shelf.remove(only)
        shelf.panelVisibilityDidChange(isVisible: false)
        shelf.undoChange()
        precondition(shelf.entries.isEmpty && preferences.storage.isEmpty)
        for index in 1...13 { precondition(shelf.receiveText("code \(index)")) }
        precondition(shelf.entries.count == 12 && shelf.entries.last?.text == "code 2")
        shelf.options.capacity = .small
        shelf.options.showsPreview = false
        precondition(shelf.receiveText("code 4") && shelf.entries.count == 12)
        precondition(shelf.receiveText("code 14") && shelf.entries.count == 6)
        precondition(shelf.entries.prefix(2).map(\.text) == ["code 14", "code 4"])
        precondition(shelf.canUndo)
        shelf.undoChange()
        precondition(shelf.entries.count == 12 && shelf.entries[0].text == "code 4")
        precondition(shelf.receiveText("code 14"))
        shelf.movePage(forward: true)
        precondition(shelf.visibleEntries.count == 3 && shelf.page == 1)
        let removed = shelf.visibleEntries.first!.id
        shelf.remove(removed)
        shelf.undoChange()
        precondition(shelf.page == 1 && shelf.visibleEntries.first?.id == removed)
        for item in shelf.visibleEntries { shelf.remove(item.id) }
        precondition(shelf.entries.count == 3 && shelf.page == 0 && shelf.pageCount == 1)
        let reopened = TextShelfModule(defaults: preferences) { _ in fatalError("不能自动复制") }
        precondition(reopened.options == shelf.options && reopened.entries.isEmpty)
        precondition(Set(preferences.storage.keys) == ["modules.options.text-shelf"])
        let data = preferences.storage.values.first!
        precondition(!String(decoding: data, as: UTF8.self).contains("code"))
        shelf.restoreDefaults()
        precondition(preferences.storage.isEmpty && shelf.entries.count == 3)

        // 只有显式操作才能打开编辑器。选择第二行时不能把编辑误用到最新一行。
        let selected = shelf.entries[1].id
        let latest = shelf.entries[0].id
        shelf.requestEditor(for: selected) { action in
            precondition(action == "edit" && shelf.editingID == selected)
            shelf.moduleActions.first { $0.id == action }!.action()
            return true
        }
        precondition(host.titles == ["编辑文字"] && shelf.editingID == latest)
        precondition(!shelf.saveDraft("   ", replacing: selected, in: session))
        precondition(!shelf.saveDraft(boundary + "a", replacing: selected, in: session))
        precondition(host.dismissals == 0 && shelf.entries[1].id == selected)
        precondition(shelf.saveDraft(snippet, replacing: selected, in: session))
        precondition(shelf.entries[0].id == selected && shelf.entries.count == 3)
        precondition(host.dismissals == 1 && host.reveals.last == .seconds(3))
        precondition(shelf.saveDraft("code 14", replacing: selected, in: session))
        precondition(shelf.entries.count == 2 && shelf.entries.first?.id == latest)
        precondition(!shelf.saveDraft("已移除", replacing: selected, in: session))
        shelf.requestEditor(for: selected) { _ in fatalError("失效行不应打开编辑器") }
        host.acceptsEditor = false
        shelf.requestEditor(for: nil) { action in
            precondition(action == "new")
            shelf.moduleActions.first { $0.id == action }!.action()
            return true
        }
        precondition(host.titles.last == "新建文字" && shelf.entries.count == 2)
        precondition(shelf.feedback == "请先完成当前编辑")
        host.acceptsEditor = true
        shelf.moduleActions.first { $0.id == "new" }!.action()
        precondition(shelf.saveDraft("最新文字", replacing: nil, in: session))
        precondition(shelf.entries.first?.text == "最新文字")
        let staleActions = shelf.moduleActions
        let opens = host.titles.count
        shelf.remove(shelf.entries[0].id)
        precondition(shelf.canUndo)
        shelf.activationDidChange(isActive: false)
        precondition(!shelf.canUndo && shelf.quitWarning == nil)
        precondition(shelf.entries.isEmpty && shelf.pageCount == 0 && shelf.feedback == nil)
        staleActions.forEach { $0.action() }
        precondition(host.titles.count == opens && clipboard.writes.count == 2 && !shelf.copy(latest))
        shelf.activationDidChange(isActive: true)
        shelf.updateDraft(pending: true, in: session)
        precondition(shelf.quitWarning == nil && !shelf.saveDraft("过期草稿", replacing: nil, in: session))
        precondition(shelf.entries.isEmpty && preferences.storage.isEmpty)
        print("文字暂存检查通过 · 缩进、字节上限、去重、分组、复制失败、撤销、未存稿、编辑、偏好隔离与停用清理")
    }
}
