import Foundation
import SwiftUI

private final class TestDefaults: UserDefaults {
    private(set) var values: [String: Data] = [:]
    override func data(forKey key: String) -> Data? { values[key] }
    override func set(_ value: Any?, forKey key: String) { values[key] = value as? Data }
    override func removeObject(forKey key: String) { values.removeValue(forKey: key) }
}

/// 合成工作区，只记录操作。目录检查使用项目内测试文件，不创建选择器，不启动访达或应用。
@MainActor
private final class TestWorkspace: QuickAccessWorkspace {
    var pending: (@MainActor ([URL]) -> Void)?
    var cancellations = 0
    var missing: URL?
    var refuses = false
    var checked: [URL] = []
    var opened: [URL] = []
    var revealed: [URL] = []
    var installed = Set(["com.apple.Terminal", "com.googlecode.iterm2"])
    var lookups = 0
    var sent: [(URL, String)] = []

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
    func application(bundleID: String) -> URL? {
        lookups += 1
        return installed.contains(bundleID) ? URL(fileURLWithPath: "/Fixture/" + bundleID) : nil
    }
    func open(_ directory: URL, in application: URL) async throws {
        if refuses { throw CocoaError(.fileNoSuchFile) }
        sent.append((directory, application.lastPathComponent))
    }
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
    static func main() async throws {
        checkPagination()
        try await checkTerminal()
        let defaults = TestDefaults()
        let workspace = TestWorkspace()
        let model = QuickAccessModule(defaults: defaults, workspace: workspace)
        let host = TestHost()
        model.connect(to: host)
        let module: any NotchModule = model
        precondition(model.id == "dev.notchbase.quick-access" && !model.isEnabledByDefault)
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

    @MainActor
    private static func checkPagination() {
        let defaults = TestDefaults()
        let workspace = TestWorkspace()
        let key = "modules.options.quick-access"
        // 旧版数据和单个损坏的设置都不应影响已选终端或其他显示选项。
        for suffix in ["", ",\"pageSize\":0", ",\"pageSize\":11", ",\"pageSize\":\(Int.min)",
                       ",\"pageSize\":\(Int.max)", ",\"pageSize\":\"5\"", ",\"pageSize\":null"] {
            let data = Data(#"{"showsFolder":false,"showsShortcuts":false,"terminal":"iTerm"\#(suffix)}"#.utf8)
            defaults.set(data, forKey: key)
            let restored = QuickAccessModule(defaults: defaults, workspace: workspace)
            precondition(restored.pageSize == 3 && restored.preferredTerminal == .iTerm)
            precondition(!restored.options.showsFolder && !restored.options.showsShortcuts)
            precondition(defaults.data(forKey: key) == data)
        }
        let model = QuickAccessModule(defaults: defaults, workspace: workspace)
        model.activationDidChange(isActive: true)
        model.options.pageSize = 1
        precondition(model.visible.isEmpty && model.pageCount == 1 && model.page == 0)
        let urls = (0..<13).map { URL(fileURLWithPath: "/Fixture/item-\($0)", isDirectory: false) }
        model.choose()
        workspace.select(urls)
        precondition(model.pageCount == 13 && model.moduleActions.map(\.id) == ["add"])
        model.options.showsShortcuts = true
        let actions = ["add"] + model.entries.prefix(6).map { "open-" + $0.id.uuidString }
        model.movePage(forward: false)
        precondition(model.page == 12 && model.visible.first?.url == urls.last)
        for size in 1...10 {
            let first = model.visible.first!
            model.options.pageSize = size
            precondition(model.pageSize == size && model.visible.contains(first))
            precondition(model.moduleActions.map(\.id) == actions)
            var all: [URL] = []
            for _ in 0..<model.pageCount {
                precondition((1...size).contains(model.visible.count))
                all += model.visible.map(\.url)
                model.movePage(forward: true)
            }
            let start = model.page * size
            precondition(all == Array(urls[start...] + urls[..<start]))
        }
        let restored = QuickAccessModule(defaults: defaults, workspace: workspace)
        precondition(restored.options == model.options && restored.pageSize == 10 && restored.entries == model.entries)
        model.movePage(forward: false)
        precondition(model.page == 1 && model.visible.count == 3)
        for entry in model.visible { model.remove(entry.id) }
        precondition(model.page == 0 && model.pageCount == 1 && model.visible.count == 10)
        model.choose()
        workspace.select(Array(urls.suffix(3)))
        precondition(model.page == 0 && model.visible.first?.url == urls[10])
        model.movePage(forward: true)
        let first = model.visible.first!
        model.restoreDefaults()
        precondition(model.pageSize == 3 && model.page == 3 && model.visible.contains(first))
        precondition(defaults.data(forKey: key) == nil && model.entries.count == 13)
        precondition(workspace.checked.isEmpty && workspace.lookups == 0)
        print("入口分页通过 · 旧偏好、异常值、每页 1 至 10 项、定位首项、翻页、增删、独立快捷操作和恢复默认")
    }

    @MainActor
    private static func checkTerminal() async throws {
        let defaults = TestDefaults()
        let workspace = TestWorkspace()
        let oldKey = "modules.options.project-terminal"
        let oldSelection = Data(#"{"destination":"terminal","personalZsh":true}"#.utf8)
        defaults.set(oldSelection, forKey: oldKey)
        defaults.set(Data(#"{"showsFolder":false,"showsShortcuts":false}"#.utf8),
                     forKey: "modules.options.quick-access")
        let model = QuickAccessModule(defaults: defaults, workspace: workspace)
        precondition(!model.options.showsFolder && !model.options.showsShortcuts)
        precondition(model.preferredTerminal == .terminal && workspace.lookups == 0)
        model.preferredTerminal = .iTerm
        let restored = QuickAccessModule(defaults: defaults, workspace: workspace)
        precondition(restored.preferredTerminal == .iTerm && defaults.data(forKey: oldKey) == oldSelection)

        let fm = FileManager.default
        let directory = URL(fileURLWithPath: fm.currentDirectoryPath)
            .appendingPathComponent("build/项目 '入口' $test #\(UUID())", isDirectory: true)
        let app = directory.appendingPathComponent("Example.app", isDirectory: true)
        let script = directory.appendingPathComponent("test.command")
        let link = directory.appendingPathComponent("Alias")
        try fm.createDirectory(at: app, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: directory) }
        try Data().write(to: script)
        try fm.createSymbolicLink(at: link, withDestinationURL: app)
        let missing = directory.appendingPathComponent("missing")
        for url in [app, link, missing, URL(string: "file://remote/tmp")!,
                    URL(string: "https://example.org/")!, URL(string: directory.absoluteString + "?bad")!] {
            precondition(QuickAccessTerminal.directory(for: url) == nil)
        }
        restored.activationDidChange(isActive: true)
        restored.choose()
        workspace.select([directory, script, app, missing])
        let ids = restored.entries.map(\.id)
        precondition(workspace.lookups == 0)
        restored.openInTerminal(ids[2])
        precondition(restored.terminalRequest == nil)
        restored.openInTerminal(ids[0])
        await restored.terminalRequest?.value
        restored.preferredTerminal = .terminal
        restored.openInTerminal(ids[1])
        await restored.terminalRequest?.value
        precondition(workspace.sent.map { $0.1 } == ["com.googlecode.iterm2", "com.apple.Terminal"])
        precondition(workspace.sent.allSatisfy { $0.0 == directory.resolvingSymlinksInPath() })
        precondition(workspace.opened.isEmpty)
        restored.open(ids[1])
        precondition(workspace.opened == [script])
        restored.openInTerminal(ids[3])
        await restored.terminalRequest?.value
        precondition(restored.warnings[ids[3]] != nil && restored.page == 1)
        workspace.refuses = true
        restored.openInTerminal(ids[0])
        await restored.terminalRequest?.value
        precondition(restored.warnings[ids[0]] != nil && restored.page == 0)
        workspace.refuses = false
        workspace.installed.remove("com.googlecode.iterm2")
        restored.preferredTerminal = .iTerm
        restored.openInTerminal(ids[0])
        await restored.terminalRequest?.value
        precondition(restored.warnings[ids[0]]?.contains("未找到 iTerm2") == true)
        restored.preferredTerminal = .terminal
        restored.openInTerminal(ids[0])
        restored.remove(ids[0])
        await restored.terminalRequest?.value
        restored.openInTerminal(ids[1])
        restored.activationDidChange(isActive: false)
        await restored.terminalRequest?.value
        precondition(workspace.sent.count == 2)
        precondition(QuickAccessModule(defaults: TestDefaults(), workspace: workspace).preferredTerminal == .terminal)
        workspace.installed.insert("com.googlecode.iterm2")
        precondition(QuickAccessModule(defaults: TestDefaults(), workspace: workspace).preferredTerminal == .iTerm)
        print("终端入口通过 · 旧偏好、自动选择、目录与文件、不打开应用包、取消与失效保护")
    }
}
