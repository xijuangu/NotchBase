import Foundation
import SwiftUI

private final class TestDefaults: UserDefaults {
    private(set) var values: [String: Data] = [:]
    override func data(forKey key: String) -> Data? { values[key] }
    override func set(_ value: Any?, forKey key: String) { values[key] = value as? Data }
    override func removeObject(forKey key: String) { values.removeValue(forKey: key) }
}

/// 合成路径和回调，只记录操作。测试不访问磁盘，不创建选择器，不启动访达或应用。
@MainActor
private final class TestWorkspace: QuickAccessWorkspace {
    var pending: (@MainActor ([URL]) -> Void)?
    var cancellations = 0
    var missing: URL?
    var refuses = false
    var checked: [URL] = []
    var opened: [URL] = []
    var revealed: [URL] = []

    func choose(_ completion: @escaping @MainActor ([URL]) -> Void) {
        precondition(pending == nil)
        pending = completion
    }

    func cancel() {
        cancellations += 1
        pending = nil
    }

    func select(_ urls: [URL]) {
        guard let callback = pending else { fatalError("选择器未打开") }
        pending = nil
        callback(urls)
    }

    func exists(_ url: URL) -> Bool { checked.append(url); return url != missing }
    func open(_ url: URL) -> Bool { opened.append(url); return !refuses }
    func reveal(_ url: URL) { revealed.append(url) }
}

@MainActor
private final class TestHost: ModuleHost {
    var requests = 0
    func reveal(for duration: Duration) -> Bool { requests += 1; return true }
    func presentEditor(title: String, content: AnyView) -> Bool { fatalError("无需编辑器") }
    func dismissEditor() { fatalError("无需编辑器") }
}

@main
struct QuickAccessChecks {
    @MainActor
    static func main() throws {
        let defaults = TestDefaults()
        let workspace = TestWorkspace()
        let model = QuickAccessModule(defaults: defaults, workspace: workspace)
        let host = TestHost()
        model.connect(to: host)
        let module: any NotchModule = model
        precondition(model.id == "quick-access" && !model.isEnabledByDefault)
        precondition(!(module is any FileDropReceiving) && !(module is any TextDropReceiving))
        _ = model.makeExpandedView()
        _ = model.makeSettingsView()
        model.choose()
        precondition(model.moduleActions.isEmpty && workspace.pending == nil && workspace.checked.isEmpty)

        model.activationDidChange(isActive: true)
        let add = model.moduleActions[0]
        add.action()
        model.choose() // 同一次请求只创建一个选择器。
        workspace.select([])
        let remote = URL(string: "file://example.org/books")!
        let web = URL(string: "https://example.org")!
        add.action()
        workspace.select([remote, web])
        precondition(model.entries.isEmpty && defaults.values.isEmpty && host.requests == 0)

        let app = URL(fileURLWithPath: "/Fixture/Design.app", isDirectory: true)
        let folder = URL(fileURLWithPath: "/Fixture/Project", isDirectory: true)
        let file = URL(fileURLWithPath: "/Fixture/Project/A B.txt", isDirectory: false)
        let duplicate = URL(fileURLWithPath: "/Fixture/Project/old/../A B.txt", isDirectory: false)
        let more = (1...4).map { URL(fileURLWithPath: "/Fixture/\($0)/A B.txt", isDirectory: false) }
        add.action()
        workspace.select([app, folder, file, duplicate, app, remote] + more)
        precondition(model.entries.map(\.url) == [app, folder, file] + more)
        precondition(model.entries.prefix(3).map(\.symbol) == ["app.fill", "folder.fill", "doc.fill"])
        precondition(model.visible.count == 3 && model.pageCount == 3 && host.requests == 1)
        precondition(workspace.checked.isEmpty && workspace.opened.isEmpty && workspace.revealed.isEmpty)
        precondition(model.moduleActions.count == 7 && Set(model.moduleActions.map(\.id)).count == 7)
        let openApp = model.moduleActions[1]
        let appID = model.entries[0].id
        let fileID = model.entries[2].id
        model.movePage(forward: false)
        precondition(model.page == 2 && model.visible.count == 1)
        let initial = model.entries
        model.moveToFront(initial[6].id)
        precondition(model.page == 0 && model.entries == [initial[6]] + initial.dropLast())
        precondition(model.moduleActions[1].id == "open-" + initial[6].id.uuidString)
        precondition(QuickAccessModule(defaults: defaults, workspace: workspace).entries == model.entries)
        for entry in initial.dropLast().reversed() { model.moveToFront(entry.id) }
        precondition(model.entries == initial && workspace.checked.isEmpty)
        model.moveToFront(UUID())
        precondition(model.entries == initial)
        add.action()
        workspace.select([file])
        precondition(model.entries.count == 7 && model.entries.first?.id == fileID && model.page == 0)
        openApp.action()
        model.open(fileID, inFinder: true)
        precondition(workspace.opened == [app] && workspace.revealed == [file])

        workspace.missing = more[3]
        let lastID = model.entries.last!.id
        model.open(lastID)
        precondition(model.warnings[lastID] != nil && model.page == 2 && model.visible.first?.id == lastID)
        precondition(workspace.opened == [app])
        workspace.missing = nil
        workspace.refuses = true
        model.open(lastID)
        precondition(model.warnings[lastID] != nil)
        workspace.refuses = false
        model.open(lastID)
        precondition(model.warnings.isEmpty && workspace.opened.last == more[3])
        model.remove(lastID)
        precondition(model.page == 1 && model.pageCount == 2)
        model.remove(appID)
        let prior = workspace.checked
        openApp.action()
        precondition(workspace.checked == prior)

        model.options.showsShortcuts = false
        model.options.showsFolder = false
        precondition(model.moduleActions.count == 1)
        precondition(!model.openHint(model.entries[0]).contains("/Fixture/"))
        let saved = model.entries
        let restored = QuickAccessModule(defaults: defaults, workspace: workspace)
        precondition(restored.entries == saved && restored.options == model.options)
        restored.restoreDefaults()
        precondition(restored.options == .init() && restored.entries == saved)
        precondition(defaults.values.count == 1 && workspace.checked == prior)

        model.choose()
        let late = workspace.pending!
        model.activationDidChange(isActive: false)
        add.action()
        model.moveToFront(saved[1].id)
        model.open(fileID)
        precondition(workspace.pending == nil && workspace.cancellations == 1 && workspace.checked == prior)
        model.activationDidChange(isActive: true)
        late([app])
        precondition(model.entries == saved)
        for entry in saved { model.remove(entry.id) }
        precondition(defaults.values.isEmpty && model.visible.isEmpty && model.page == 0)

        let key = "modules.data.quick-access.entries"
        let unsafe = [QuickAccessModule.Entry(id: UUID(), url: web),
                      .init(id: UUID(), url: remote), .init(id: appID, url: app),
                      .init(id: appID, url: file), .init(id: UUID(), url: app)]
        defaults.set(try JSONEncoder().encode(unsafe), forKey: key)
        precondition(QuickAccessModule(defaults: defaults, workspace: workspace).entries.map(\.url) == [app])
        defaults.set(Data([0xff]), forKey: key)
        precondition(QuickAccessModule(defaults: defaults, workspace: workspace).entries.isEmpty)
        precondition(workspace.checked == prior)
        print("常用入口检查通过 · 显式选择、去重与移到最前、隐藏路径、快捷操作、失效重试、停用取消、独立重置和安全恢复")
    }
}
