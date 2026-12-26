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
    static func main() throws {
        let manager = FileManager.default
        let directory = URL(fileURLWithPath: manager.currentDirectoryPath, isDirectory: true)
            .appendingPathComponent("build/text-shelf-\(UUID())", isDirectory: true)
        defer { try? manager.removeItem(at: directory) }
        let snapshot = ShelfSnapshot("text", directory: directory)
        let preferences = TextPreferences()
        let host = TextHost()
        let clipboard = ClipWriter()
        let shelf = TextShelfModule(defaults: preferences, snapshot: snapshot, writeText: clipboard.write)
        shelf.connect(to: host)
        let module: any NotchModule = shelf
        precondition(module.id == "dev.notchbase.text-shelf" && !module.isEnabledByDefault)
        precondition(shelf.options.restoreOnLaunch && !manager.fileExists(atPath: directory.path))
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
        let legacy = try Data(contentsOf: directory.appending(path: "text.plist"))
        let texts = try PropertyListDecoder().decode([String].self, from: legacy)
        precondition(texts.first?.utf8.elementsEqual(snippet.utf8) == true, "旧版文字列表必须保留缩进与换行")
        precondition(shelf.entries[0].preview == "if let x = value { print(x) }")
        precondition(shelf.entries[0].characterCount == snippet.count)
        let original = shelf.entries[0].id
        precondition(shelf.receiveText("é") && shelf.receiveText("e\u{301}"))
        precondition(shelf.entries.count == 4 && shelf.pageCount == 2)
        precondition(shelf.entries[0].text.utf8.elementsEqual("e\u{301}".utf8))
        shelf.movePage(forward: false)
        precondition(shelf.page == 1 && shelf.visibleEntries.count == 1)
        precondition(shelf.receiveText(snippet) && shelf.page == 0 && shelf.entries.count == 4)
        precondition(shelf.entries.first?.id == original && clipboard.writes.isEmpty)
        precondition(shelf.copy(original) && clipboard.writes[0].utf8.elementsEqual(snippet.utf8))
        precondition(shelf.copiedID == original && shelf.quitWarning == nil)
        clipboard.writable = false
        precondition(!shelf.copy(original) && clipboard.writes.count == 1 && shelf.entries.count == 4)
        precondition(shelf.feedback == "复制失败，请重试" && shelf.copiedID == nil)
        shelf.pageDidClose()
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
        precondition(shelf.canUndo)
        shelf.pageDidClose()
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
        let reopened = TextShelfModule(defaults: preferences, snapshot: snapshot) { _ in fatalError("不能自动复制") }
        precondition(reopened.options == shelf.options && reopened.entries.isEmpty)
        precondition(Set(preferences.storage.keys) == ["modules.options.text-shelf"])
        let data = preferences.storage.values.first!
        precondition(!String(decoding: data, as: UTF8.self).contains("code"))
        shelf.options.restoreOnLaunch = false
        precondition(shelf.quitWarning != nil)
        shelf.restoreDefaults()
        let saved = try snapshot.load()
        precondition(preferences.storage.isEmpty && shelf.entries.count == 3 && saved == shelf.entries.map(\.text))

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
        let priorIDs = shelf.entries.map(\.id)
        precondition(shelf.saveDraft("code 14", replacing: selected, in: session))
        precondition(shelf.canUndo && shelf.entries.count == 2 && host.reveals.last == .seconds(5))
        shelf.undoChange()
        precondition(shelf.entries.map(\.id) == priorIDs && shelf.entries.first?.text == snippet)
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
        let remaining = shelf.entries.map(\.text)
        shelf.activationDidChange(isActive: false)
        precondition(!shelf.canUndo && shelf.quitWarning == nil)
        precondition(shelf.entries.isEmpty && shelf.pageCount == 0 && shelf.feedback == nil)
        staleActions.forEach { $0.action() }
        precondition(host.titles.count == opens && clipboard.writes.count == 2 && !shelf.copy(latest))
        shelf.activationDidChange(isActive: true)
        shelf.updateDraft(pending: true, in: session)
        precondition(shelf.quitWarning == nil && !shelf.saveDraft("过期草稿", replacing: nil, in: session))
        precondition(shelf.entries.map(\.text) == remaining && !remaining.isEmpty && preferences.storage.isEmpty)
        precondition(shelf.discardRestoredContent() && shelf.entries.isEmpty && shelf.options.restoreOnLaunch)
        let discarded = try snapshot.load()
        precondition(discarded.isEmpty)
        try checkRestoration(snapshot, directory: directory)
        try checkDraftWriteFailure(snapshot, directory: directory)
        print("文字暂存检查通过 · 字节保真、去重、分组、复制失败、撤销、编辑、偏好隔离、默认恢复与删除重试")
    }

    @MainActor
    private static func checkDraftWriteFailure(_ snapshot: ShelfSnapshot, directory: URL) throws {
        let host = TextHost()
        let shelf = TextShelfModule(defaults: TextPreferences(), snapshot: snapshot) { _ in fatalError("不应复制") }
        shelf.connect(to: host)
        shelf.activationDidChange(isActive: true)
        let session = shelf.sessionID!
        precondition(shelf.receiveText("编辑前"))
        let original = shelf.entries[0].id
        shelf.updateDraft(pending: true, in: session)

        // 打开编辑器后，本机副本变得不可写。失败时保留草稿、原行和确认提示。
        let file = directory.appending(path: "text.plist")
        try snapshot.save([])
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
        precondition(!shelf.saveDraft("编辑后", replacing: original, in: session), "写入失败时不得关闭编辑器")
        precondition(shelf.entries.map(\.text) == ["编辑前"] && !shelf.canUndo)
        precondition(host.dismissals == 0 && shelf.editorCloseWarning != nil)
        precondition(shelf.disableWarning != nil && shelf.quitWarning != nil)
        try FileManager.default.removeItem(at: file)
        precondition(shelf.saveDraft("编辑后", replacing: original, in: session))
        let saved = try snapshot.load()
        precondition(saved == ["编辑后"] && shelf.entries.first?.id == original && host.dismissals == 1)
        precondition(shelf.snapshotWarning == nil && shelf.editorCloseWarning == nil && shelf.quitWarning == nil)

        // 关闭恢复时只改内存，不检查磁盘权限。
        shelf.options.restoreOnLaunch = false
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
        shelf.updateDraft(pending: true, in: session)
        precondition(shelf.saveDraft("仅在内存", replacing: nil, in: session))
        precondition(host.dismissals == 2 && shelf.entries.first?.text == "仅在内存" && shelf.snapshotWarning == nil)
        try FileManager.default.removeItem(at: file)
    }

    @MainActor
    private static func checkRestoration(_ snapshot: ShelfSnapshot, directory: URL) throws {
        let manager = FileManager.default
        let preferences = TextPreferences()
        let key = "modules.options.text-shelf"
        let legacy = Data(#"{"capacity":6,"showsPreview":false}"#.utf8)
        preferences.set(legacy, forKey: key)
        func makeShelf() -> TextShelfModule {
            TextShelfModule(defaults: preferences, snapshot: snapshot) { _ in fatalError("恢复不能触碰剪贴板") }
        }
        func bytes(_ texts: [String]) -> [Data] { texts.map { Data($0.utf8) } }
        func expectSnapshot(_ expected: [String]) throws {
            let saved = try snapshot.load()
            precondition(bytes(saved) == bytes(expected))
        }

        let legacyShelf = makeShelf()
        precondition(legacyShelf.options.restoreOnLaunch && legacyShelf.options.capacity == .small && !legacyShelf.options.showsPreview)
        precondition(preferences.storage == [key: legacy])
        legacyShelf.options.restoreOnLaunch = false
        try snapshot.save(["旧副本"])
        let shelf = makeShelf()
        precondition(!shelf.options.restoreOnLaunch)
        shelf.activationDidChange(isActive: true)
        let session = shelf.sessionID!
        let snippet = "\tlet token = 42\r\n  "
        let nfc = "é"
        let nfd = "e\u{301}"
        precondition(shelf.entries.isEmpty && shelf.receiveText(snippet))
        precondition(shelf.receiveText(nfc) && shelf.receiveText(nfd))
        try expectSnapshot(["旧副本"])
        precondition(shelf.disableWarning != nil && shelf.quitWarning != nil)
        shelf.updateDraft(pending: true, in: session)
        shelf.options.restoreOnLaunch = true
        try expectSnapshot([nfd, nfc, snippet])
        precondition(!String(decoding: preferences.storage[key]!, as: UTF8.self).contains("token"))
        precondition(shelf.quitWarning != nil && shelf.disableWarning != nil && shelf.editorCloseWarning != nil)
        precondition(!shelf.saveDraft("   ", replacing: nil, in: session) && shelf.quitWarning != nil)
        try expectSnapshot([nfd, nfc, snippet])
        let changed = snippet + "// 已保存\n"
        precondition(shelf.saveDraft(changed, replacing: shelf.entries[2].id, in: session))
        precondition(shelf.quitWarning == nil && shelf.disableWarning == nil && shelf.editorCloseWarning == nil)
        try expectSnapshot([changed, nfd, nfc])
        shelf.remove(shelf.entries[1].id)
        try expectSnapshot([changed, nfc])
        shelf.undoChange()
        try expectSnapshot([changed, nfd, nfc])
        precondition(shelf.receiveText(nfc))
        let expected = [nfc, changed, nfd]
        try expectSnapshot(expected)

        // 停用只清内存。会话切换后，原编辑器的迟到回调不得修改本机副本。
        shelf.activationDidChange(isActive: false)
        precondition(shelf.entries.isEmpty && shelf.sessionID == nil)
        try expectSnapshot(expected)
        shelf.activationDidChange(isActive: true)
        precondition(bytes(shelf.entries.map(\.text)) == bytes(expected))
        precondition(!shelf.saveDraft("迟到草稿", replacing: nil, in: session))
        shelf.activationDidChange(isActive: false)
        let reopened = makeShelf()
        precondition(reopened.entries.isEmpty && reopened.options.restoreOnLaunch)
        reopened.activationDidChange(isActive: true)
        precondition(bytes(reopened.entries.map(\.text)) == bytes(expected))
        reopened.options.restoreOnLaunch = false
        try expectSnapshot([])
        precondition(bytes(reopened.entries.map(\.text)) == bytes(expected) && reopened.quitWarning != nil)
        precondition(!makeShelf().options.restoreOnLaunch)
        let off = makeShelf()
        off.activationDidChange(isActive: true)
        precondition(off.receiveText("临时文字"))
        off.activationDidChange(isActive: false)
        off.activationDidChange(isActive: true)
        precondition(off.entries.isEmpty && off.discardRestoredContent() && !makeShelf().options.restoreOnLaunch)
        reopened.options.restoreOnLaunch = true
        reopened.clear()
        try expectSnapshot([])
        precondition(reopened.quitWarning == nil && reopened.options.restoreOnLaunch)
        precondition(reopened.receiveText("末条"))
        reopened.remove(reopened.entries[0].id)
        try expectSnapshot([])
        reopened.undoChange()
        try expectSnapshot(["末条"])
        reopened.activationDidChange(isActive: false)

        // 只恢复合法正文。缩小容量时保留现有内容，下一次新增才执行新的限制。
        let many = (1...32).map { "第 \($0) 段" }
        try snapshot.save([" \r\n", String(repeating: "x", count: TextShelfModule.maxBytes + 1), nfc, nfc, nfd] + many)
        let restored = makeShelf()
        restored.activationDidChange(isActive: true)
        precondition(bytes(restored.entries.map(\.text)) == bytes([nfc, nfd] + Array(many.prefix(22))))
        precondition(restored.receiveText("新段") && restored.entries.count == 6)
        try expectSnapshot(restored.entries.map(\.text))
        restored.activationDidChange(isActive: false)
        precondition(restored.discardRestoredContent() && makeShelf().options.restoreOnLaunch)
        precondition(!restored.options.showsPreview && restored.options.capacity == .small)
        try expectSnapshot([])

        // 旧副本可写但暂时无法解码时，保护原始数据并保留编辑器中的草稿。
        restored.activationDidChange(isActive: true)
        precondition(restored.receiveText("未能保存时保留列表"))
        let file = try manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil).first!
        let damaged = Data("bad plist".utf8)
        try damaged.write(to: file)
        let blocked = makeShelf()
        let editor = TextHost()
        blocked.connect(to: editor)
        blocked.activationDidChange(isActive: true)
        let blockedSession = blocked.sessionID!
        precondition(!blocked.receiveText("新投放") && blocked.snapshotWarning != nil && blocked.entries.isEmpty)
        blocked.updateDraft(pending: true, in: blockedSession)
        precondition(!blocked.saveDraft("草稿", replacing: nil, in: blockedSession))
        precondition(blocked.editorCloseWarning != nil && editor.dismissals == 0)
        let preserved = try Data(contentsOf: file)
        precondition(preserved == damaged)
        try snapshot.save(["原文"])
        precondition(blocked.saveDraft("草稿", replacing: nil, in: blockedSession))
        precondition(blocked.snapshotWarning == nil && blocked.editorCloseWarning == nil && editor.dismissals == 1)
        try expectSnapshot(["草稿", "原文"])
        try damaged.write(to: file)
        let disabled = makeShelf()
        disabled.activationDidChange(isActive: true)
        disabled.options.restoreOnLaunch = false
        precondition(disabled.receiveText("临时") && disabled.snapshotWarning == nil)
        try expectSnapshot([])
        disabled.options.restoreOnLaunch = true

        // 用临时目录模拟无法读取、覆盖或安全删除的本机副本。
        try snapshot.save([])
        try manager.createDirectory(at: file, withIntermediateDirectories: false)
        let unreadable = makeShelf()
        unreadable.activationDidChange(isActive: true)
        precondition(unreadable.snapshotWarning != nil && unreadable.quitWarning != nil && unreadable.entries.isEmpty)
        precondition(restored.receiveText("新增") && restored.snapshotWarning != nil)
        precondition(restored.quitWarning != nil && restored.disableWarning != nil)
        precondition(!restored.discardRestoredContent() && restored.snapshotWarning != nil && restored.entries.count == 2)
        try manager.removeItem(at: file)
        precondition(restored.discardRestoredContent() && restored.snapshotWarning == nil && restored.entries.isEmpty)
        precondition(restored.quitWarning == nil && makeShelf().options.restoreOnLaunch)
    }
}
