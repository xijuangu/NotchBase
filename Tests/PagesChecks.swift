import NotchBaseSDK
import SwiftUI

@main @MainActor
struct PagesChecks {
    static func main() throws {
        if let argument = CommandLine.arguments.dropFirst().first {
            let token = UUID(uuidString: argument)!
            let reopened = PagesModule(directory: URL.temporaryDirectory.appending(path: token.uuidString))
            let host = ListHost()
            reopened.connect(to: host)
            reopened.activationDidChange(isActive: true)
            precondition(reopened.items.map(\.title) == ["备份", "备份", "核对"] && reopened.items.allSatisfy(\.done))
            reopened.setDone(false, for: reopened.items[2].id)
            reopened.availableModuleActions.first { $0.id == "complete" }!.action()
            precondition(host.results.isEmpty)
            reopened.availableModuleActions.first { $0.id == "clear" }!.action()
            precondition(reopened.items.isEmpty)
            return
        }
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let module = PagesModule(directory: folder)
        let host = ListHost()
        module.connect(to: host)
        module.activationDidChange(isActive: true)
        precondition(module.items.isEmpty)
        precondition(module.receiveText("  备份  \r\n \n备份\n核对"))
        precondition(module.items.map(\.title) == ["备份", "备份", "核对"])
        let first = module.availableModuleActions.first { $0.id == "complete" }!
        first.action()
        first.action()
        precondition(module.items.map(\.done) == [true, false, false])
        module.availableModuleActions.first { $0.id == "complete" }!.action()
        precondition(host.results.isEmpty)
        module.availableModuleActions.first { $0.id == "complete" }!.action()
        precondition(host.results == ["清单已完成"])
        module.activationDidChange(isActive: false)
        let relaunch = Process()
        relaunch.executableURL = Bundle.main.executableURL
        relaunch.arguments = [folder.lastPathComponent]
        try relaunch.run()
        relaunch.waitUntilExit()
        precondition(relaunch.terminationStatus == 0)
        module.connect(to: host)
        module.activationDidChange(isActive: true)
        precondition(module.items.isEmpty && host.results.count == 1)
        precondition(module.receiveText("下一组"))
        module.availableModuleActions.first { $0.id == "complete" }!.action()
        precondition(host.results.count == 2)
        print("PASS checklist · duplicate titles, one result, new process and cleanup")
        try checkFailure(in: folder.appending(path: "inaccessible"))
        checkLimits(in: folder.appending(path: "limits"))
        checkPages(in: folder.appending(path: "pages"))
        checkSettings(in: folder.appending(path: "settings"))
        checkEditor(in: folder.appending(path: "editor"))
    }

    private static func checkEditor(in folder: URL) {
        let host = ListHost()
        let module = PagesModule(directory: folder)
        module.connect(to: host)
        module.activationDidChange(isActive: true)
        let add = module.availableModuleActions.first { $0.id == "add" }!
        add.action()
        precondition(host.editing)
        module.draft = "这条会取消"
        precondition(module.editorCloseWarning != nil && module.replacementWarning != nil)
        module.finishEditing(save: false)
        precondition(module.items.isEmpty && module.editorCloseWarning == nil && !host.editing)
        add.action()
        module.draft = String(repeating: "x", count: 201)
        module.finishEditing(save: true)
        precondition(host.editing && module.draft.count == 201 && module.items.isEmpty)
        module.draft = "清点\n登记"
        module.finishEditing(save: true)
        precondition(!host.editing && module.draft.isEmpty && module.items.map(\.title) == ["清点", "登记"])
        print("PASS checklist · cancel, retain rejected input and save multiple lines")
    }

    private static func checkSettings(in folder: URL) {
        let suite = "PagesChecks." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let module = PagesModule(directory: folder, defaults: defaults)
        module.activationDidChange(isActive: true)
        precondition(module.receiveText("甲\n乙\n丙"))
        module.turnPage(forward: true)
        var draft = module.options
        draft.pageSize = 4
        draft.showCount = false
        precondition(module.page == 1 && module.pageCount == 2 && module.makeCompactLeadingView() != nil)
        module.apply(draft)
        precondition(module.page == 0 && module.pageCount == 1 && module.makeCompactLeadingView() == nil)
        let saved = PagesModule(directory: folder, defaults: defaults)
        saved.activationDidChange(isActive: true)
        precondition(saved.options == draft && saved.visible.count == 3)
        saved.restoreDefaults()
        precondition(saved.items.count == 3 && saved.pageCount == 2 && saved.makeCompactLeadingView() != nil)
        print("PASS checklist · settings apply on save, persist and reset independently")
    }

    private static func checkPages(in folder: URL) {
        let module = PagesModule(directory: folder)
        module.activationDidChange(isActive: true)
        func height(_ width: CGFloat) -> CGFloat {
            let card = module.makeExpandedView().frame(width: width).environment(\.colorScheme, .dark)
            return NSHostingView(rootView: card).fittingSize.height
        }
        precondition(module.visible.isEmpty && height(354) > 0)
        precondition(module.receiveText("校稿"))
        let one = height(354)
        precondition(module.pageCount == 1 && module.visible.count == 1)
        precondition(module.receiveText("导出\n归档"))
        precondition(module.pageCount == 2 && module.visible.count == 2)
        module.setDone(true, for: module.visible[0].id)
        let heights = [height(354), height(600)]
        module.turnPage(forward: true)
        precondition(module.visible.map(\.title) == ["归档"])
        precondition(one < heights[0] && [height(354), height(600)] == heights)
        module.setDone(true, for: module.visible.last!.id)
        module.turnPage(forward: false)
        precondition(module.visible.map(\.done) == [true, false])
        module.turnPage(forward: false)
        module.availableModuleActions.first { $0.id == "clear" }!.action()
        precondition(module.page == 0 && module.visible.map(\.title) == ["导出"])
        print("PASS checklist · compact first page, stable controls and cross-page cleanup")
    }

    private static func checkLimits(in folder: URL) {
        let module = PagesModule(directory: folder)
        module.activationDidChange(isActive: true)
        let longest = String(repeating: "🧩", count: 100)
        precondition(!module.receiveText(" \r\n \n") && module.receiveText(longest))
        precondition(!module.receiveText("整批拒绝\n" + longest + "x"))
        precondition(module.warning?.contains("第 2 项") == true)
        precondition(module.items.map(\.title) == [longest])
        precondition(module.receiveText(String(repeating: "复查\n", count: 99)))
        precondition(!module.receiveText("超过一百项") && module.items.count == 100)
        precondition(module.warning?.contains("清理") == true)
        module.activationDidChange(isActive: true)
        precondition(module.items.count == 100)
        print("PASS checklist · UTF-16 and list limits, no partial appends")
    }

    private static func checkFailure(in folder: URL) throws {
        let files = FileManager.default
        let module = PagesModule(directory: folder)
        let host = ListHost()
        module.connect(to: host)
        module.activationDidChange(isActive: true)
        precondition(module.receiveText("保存前"))
        let backup = folder.appendingPathExtension("original")
        try files.moveItem(at: folder, to: backup)
        try Data().write(to: folder)
        let finish = module.availableModuleActions.first { $0.id == "complete" }!
        finish.action()
        precondition(!module.items[0].done && host.results.isEmpty && module.warning != nil)
        precondition(!module.receiveText("勿丢失") && module.items.count == 1)
        try files.removeItem(at: folder)
        try files.moveItem(at: backup, to: folder)
        module.activationDidChange(isActive: false)
        module.connect(to: host)
        module.activationDidChange(isActive: true)
        precondition(module.items.map(\.title) == ["保存前"] && !module.items[0].done)
        module.availableModuleActions.first { $0.id == "complete" }!.action()
        precondition(host.results.count == 1 && module.warning == nil)

        let snapshot = ShelfSnapshot(module.id, directory: folder)
        try snapshot.save(["损坏的旧副本"])
        module.activationDidChange(isActive: true)
        precondition(!module.ready && !module.receiveText("不应覆盖"))
        precondition(module.makeCompactLeadingView() == nil)
        let preserved = try snapshot.load()
        precondition(preserved == ["损坏的旧副本"])
        try snapshot.save([])
        module.availableModuleActions.first { $0.id == "retry" }!.action()
        precondition(module.ready && module.receiveText("恢复"))
        precondition(module.discardRestoredContent())
        module.activationDidChange(isActive: true)
        precondition(module.items.isEmpty)
        print("PASS checklist · write refusal, retry, corrupt data and confirmed removal")
    }
}

@MainActor
private final class ListHost: ModuleHost, CompactNoticeDelivery {
    var results: [String] = []
    func post(_ notice: CompactNotice, kind: NoticeKind) -> (any CompactNoticeTicket)? {
        precondition(kind == .result)
        results.append(notice.accessibilityLabel)
        return nil // Simulate mute.
    }
    func post(_ notice: CompactNotice) -> (any CompactNoticeTicket)? { fatalError("Use an explicit result") }
    func reveal(for duration: Duration) -> Bool { false }
    var editing = false
    func presentEditor(title: String, content: AnyView) -> Bool {
        precondition(NSHostingView(rootView: content).fittingSize.height > 0)
        editing = true
        return true
    }
    func dismissEditor() { editing = false }
}
