import AppKit
import SwiftUI
import SwiftTerm

@MainActor
private final class WorkflowHost: ModuleHost {
    var allowed = true
    var editor: AnyView?
    func presentEditor(title: String, content: AnyView) -> Bool {
        if allowed { editor = content }
        return allowed
    }
    func dismissEditor() { editor = nil }
    func reveal(for duration: Duration) -> Bool { true }
}

/// 使用独立的本地 zsh、偏好域、命名粘贴板和离屏宿主。编辑器启动请求只在内存中核对。
@main
@MainActor
enum TerminalWorkflowChecks {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        Task { @MainActor in
            do { try await exercise(); exit(0) }
            catch { print("工作流检查失败", error); exit(1) }
        }
        app.run()
    }

    private static func wait(_ why: String, until condition: () -> Bool) async throws {
        for _ in 0..<180 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(30))
        }
        fatalError(why)
    }

    private static func run(_ command: String, on tab: TerminalSession) async throws -> Int {
        let previous = tab.navigation.entries.first?.id
        tab.view.send(txt: command + "\r")
        try await wait("命令未完成 " + command) {
            let item = tab.navigation.entries.first
            return item?.id != previous && item?.status != nil && tab.hasEmptyPrompt
        }
        return tab.navigation.entries[0].id
    }

    private static func field(in window: NSWindow) async throws -> TerminalSearchField.Field {
        func locate(_ view: NSView?) -> TerminalSearchField.Field? {
            if let field = view as? TerminalSearchField.Field, field.currentEditor() != nil { return field }
            for child in view?.subviews ?? [] { if let match = locate(child) { return match } }
            return nil
        }
        try await wait("搜索框未获焦") { locate(window.contentView) != nil }
        return locate(window.contentView)!
    }

    private static func submit(_ text: String, to field: TerminalSearchField.Field, down: Bool = false) async throws {
        let editor = field.currentEditor() as! NSTextView
        editor.string = text
        field.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
        if down {
            precondition(field.control(field, textView: editor, doCommandBy: #selector(NSResponder.moveDown(_:))))
        }
        precondition(field.control(field, textView: editor, doCommandBy: #selector(NSResponder.insertNewline(_:))))
    }

    private static func commandChecks(_ model: TerminalModule, _ tab: TerminalSession, _ window: NSWindow,
                                      _ defaults: UserDefaults) async throws {
        let view = tab.view
        func key(_ key: String) -> Bool {
            let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 1,
                windowNumber: window.windowNumber, context: nil, characters: key, charactersIgnoringModifiers: key,
                isARepeat: false, keyCode: 40)!
            return model.handleWorkspaceKey(event)
        }
        for text in [" echo private", "echo\nexit", "export MY_TOKEN=demo", "curl -H 'Authorization: a'",
                     "echo https://id:pw@host", "passWord=demo", "docker login -p demo", "curl -u a:b site", String(repeating: "x", count: 1025)] {
            precondition(!TerminalCommands.allowed(text), text)
        }
        precondition(!TerminalCommands.allowed("curl example", excluding: "ssh， CURL"))
        precondition(!TerminalCommands.under("/project2", "/project") && TerminalCommands.under("/project/swift", "/project"))
        _ = try await run("printf '\\u5f69\\u8679\\n'", on: tab)
        precondition(tab.block(tab.navigation.entries[0].id)?.output == "彩虹\n")
        _ = try await run("echo hidden-token-123", on: tab)
        _ = try await run(" echo nonpublic", on: tab)
        _ = try await run("echo 中文构建", on: tab)
        let last = try await run("echo 中文构建", on: tab)
        var snapshot = TerminalCommands(model: model, tab: tab)
        func matches(_ query: String, _ scope: TerminalCommands.Scope) -> [TerminalCommands.Row] {
            snapshot.results(query, scope: scope, options: model.options)
        }
        precondition(matches("中建", .all).map(\.id) == [.command(last)])
        precondition(matches("建中", .all).isEmpty && matches("中中", .all).isEmpty)
        precondition(matches("中建", .history).count == 2 && matches("中建", .project).count == 2)
        precondition(matches("hidden-token", .history).isEmpty && matches("nonpublic", .history).isEmpty)
        precondition(matches("false", .failed).count == 1 && matches("查输", .all).first?.id == .find)
        precondition(matches("彩虹", .history).isEmpty)
        let plain = String(decoding: try JSONEncoder().encode(model.options), as: UTF8.self)
        precondition(!plain.contains("中文构建") && !plain.contains("hidden-token") && !plain.contains("nonpublic"))
        model.options.favorites = ["echo saved-one", "echo saved-two"]
        precondition(TerminalModule(defaults: defaults).options.favorites == model.options.favorites)
        precondition(matches("", .stars).count == 2)
        model.options.excludedPrefixes = "echo"
        snapshot = TerminalCommands(model: model, tab: tab)
        precondition(matches("echo", .history).isEmpty && matches("", .stars).isEmpty)
        model.options.excludedPrefixes = ""
        view.setMarkedText("拼", selectedRange: NSRange(location: 1, length: 0),
                           replacementRange: NSRange(location: NSNotFound, length: 0))
        precondition(view.hasMarkedText() && !key("k") && !key("d") && !key("t") && !key("f"))
        view.unmarkText()
        precondition(!view.hasMarkedText())
        precondition(key("k") && model.deck == .quick)
        let input = try await field(in: window)
        try await submit("saved", to: input, down: true)
        try await wait("快速命令未回填") { model.deck == nil && !tab.hasEmptyPrompt }
        precondition(tab.navigation.entries.first?.id == last && !tab.isBusy)
        view.send(txt: "\r")
        try await wait("回车确认后未执行") { tab.navigation.entries.first?.id != last && tab.hasEmptyPrompt }
        precondition(tab.block(tab.navigation.entries[0].id)?.command == "echo saved-two")
        precondition(key("y") && model.deck == .blocks)
        model.options.commandTitles = false
        precondition(model.deck == nil)
        snapshot = TerminalCommands(model: model, tab: tab)
        precondition(matches("saved", .all).isEmpty && matches("false", .history).isEmpty)
        model.options.commandTitles = true
        model.options.favorites = []
        print("快速命令通过 · 键盘焦点、组字保护、模糊匹配、目录边界、去重、隐私过滤、显式收藏与填入不执行")
    }

    private static func exercise() async throws {
        let name = "dev.notchbase.workflow." + UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let base = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
            .appendingPathComponent("build/checks/" + UUID().uuidString, isDirectory: true)
        let child = base.appendingPathComponent("项目 A", isDirectory: true)
        try FileManager.default.createDirectory(at: child, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let host = WorkflowHost()
        let model = TerminalModule(defaults: defaults)
        model.connect(to: host)
        model.activationDidChange(isActive: true)
        defer { model.activationDidChange(isActive: false) }
        model.options.folder = base
        model.moduleActions[0].action()
        guard let first = model.selected, let editor = host.editor else { fatalError("终端未启动") }
        let presenter = ModuleEditor()
        let window = presenter.makePanel(title: "测试", content: editor, workspace: model)
        window.setFrameOrigin(NSPoint(x: -6500, y: -6500))
        window.setContentSize(NSSize(width: 850, height: 470))
        window.layoutIfNeeded()
        defer { window.close() }
        try await wait("未能识别本地空提示符") { first.view.window === window && first.hasEmptyPrompt }
        let command = "printf '输出 %d\\n\\n结尾' 14"
        let id = try await run(command, on: first)
        let next = try await run("false", on: first)
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        guard let block = first.block(id) else { fatalError("无法提取命令块") }
        precondition(block.command == command && block.output == "输出 14\n\n结尾", "命令提取错误 \(block)")
        first.navigation.jump(.entry(id))
        let frame = first.view.frame
        let view = first.view
        let offset = view.terminal.getTopVisibleRow()
        func shortcut(_ key: String, _ flags: NSEvent.ModifierFlags, _ code: UInt16) -> Bool {
            let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 1,
                windowNumber: window.windowNumber, context: nil, characters: key, charactersIgnoringModifiers: key,
                isARepeat: false, keyCode: code)!
            return window.performKeyEquivalent(with: event)
        }
        precondition(shortcut("b", .command, 11) && model.deck == .blocks)
        try await Task.sleep(for: .milliseconds(160))
        precondition(!view.acceptsPaths && view.frame == frame && view.window === window)
        precondition(first.copyBlock(id, part: .command, to: board) == "已复制命令")
        precondition(board.string(forType: .string) == command)
        precondition(first.copyBlock(id, part: .output, to: board) == "已复制输出")
        precondition(board.string(forType: .string) == block.output)
        _ = first.copyBlock(next, part: .output, to: board)
        precondition(board.string(forType: .string) == block.output)
        precondition(shortcut("\u{1b}", [], 53) && model.deck == nil)
        try await wait("关闭阅读未归还焦点") { window.firstResponder === view }
        precondition(view.terminal.getTopVisibleRow() == offset && view.frame == frame)
        model.show(.blocks)
        precondition(model.recallBlock(id, in: first) == nil)
        try await wait("未填入命令") { !first.hasEmptyPrompt }
        try await Task.sleep(for: .milliseconds(100))
        precondition(first.navigation.entries.first?.id == next && !first.isBusy)
        model.show(.blocks)
        precondition(model.recallBlock(next, in: first) != nil && model.deck == .blocks)
        model.show(nil)
        view.send(txt: "\r")
        try await wait("回车后未执行原命令") { first.navigation.entries.first?.id != next && first.hasEmptyPrompt }
        precondition(first.block(first.navigation.entries[0].id)?.command == command)
        precondition(first.copyBlock(id, part: .output, expected: "过时输出", to: board).contains("变化"))
        precondition(board.string(forType: .string) == block.output)
        try await commandChecks(model, first, window, defaults)
        let file = child.appendingPathComponent("文件.swift")
        try Data().write(to: file)
        first.navigation.resolve(file.path + ":42:9:", at: nil, row: nil)
        try await wait("未识别行列") { first.navigation.location?.column == 9 }
        var requests = 0
        first.navigation.openEditor(.cursor) { editor, site in
            precondition(site.url.path == file.path && site.line == 42 && site.column == 9 && editor == .cursor)
            requests += 1
            throw TerminalEditor.Failure.unavailable(.cursor)
        }
        first.navigation.openEditor(.xcode) { _, _ in fatalError("重复启动编辑器") }
        try await wait("编辑器缺失无反馈") { first.navigation.notice?.contains("Cursor") == true && requests == 1 }
        first.navigation.dismissFile()
        print("命令块与编辑器检查通过 · 复制输入和输出、无换行、回填不执行、保护编辑行、原视口与焦点、模拟定位请求")
        _ = try await run("cd '项目 A'", on: first)
        first.rename("编译")
        model.divide(.columns)
        guard let second = model.selected, first !== second else { fatalError("新建分屏失败") }
        try await wait("分屏未就绪") { second.hasEmptyPrompt && second.view.window === window }
        second.rename("测试")
        model.split?.fraction = 0.42
        model.options.editor = .vscode
        model.options.theme = .graphite
        first.hostCurrentDirectoryUpdate(source: view, directory: "file://localhost/false-report")
        precondition(shortcut("p", [.command, .shift], 35) && model.deck == .projects)
        let project = try model.saveProject(named: "  NotchBase  ")
        precondition(project.tabs[0].folder.path == child.path && project.tabs[1].folder.path == base.path)
        precondition(project.pair?.first == 0 && project.pair?.second == 1 && project.selection == 1)
        precondition(project.name == "NotchBase" && project.theme == .graphite)
        precondition((try? model.saveProject(named: "notchbase")) == nil)
        precondition((try? model.saveProject(named: "无\n效")) == nil)
        model.options.launchProject = project.id
        let saved = TerminalModule(defaults: defaults)
        precondition(saved.launchProject == project && saved.options.editor == .vscode && saved.tabs.isEmpty)
        let duplicate = TerminalProject(id: UUID(), name: "notchbase", tabs: project.tabs, selection: 0,
                                        pair: nil, theme: .midnight, fontSize: 14)
        let malformed = TerminalProject(id: UUID(), name: "坏布局", tabs: project.tabs, selection: 4,
                                        pair: project.pair, theme: .graphite, fontSize: 14)
        precondition(TerminalProject.validated([project, duplicate, malformed]) == [project])
        for index in 2...8 { try model.saveProject(named: "项目 \(index)") }
        precondition((try? model.saveProject(named: "超过限制")) == nil)
        for item in model.options.projects.dropFirst() { model.removeProject(item.id) }
        let refreshed = try model.saveProject(named: project.name, replacing: project.id)
        precondition(refreshed == project && model.options.projects.count == 1)
        let data = try JSONEncoder().encode(model.options)
        let json = String(decoding: data, as: UTF8.self)
        precondition(!json.contains("printf") && !json.contains("输出 14") && !json.contains("false-report"))
        let switcher = TerminalCommands(model: model, tab: second)
        precondition(switcher.results("nb", scope: .all, options: model.options).first?.id == .workspace(project.id))
        precondition(switcher.results("编译", scope: .all, options: model.options).first?.id == .tab(first.id))
        model.show(.quick)
        let commandField = try await field(in: window)
        try await submit("nb", to: commandField)
        try await wait("未预览工作区") { model.deck == .projects && model.projectPreview == project.id }
        precondition(first.isLive && second.isLive && model.restoring == nil)
        model.restore(project.id)
        precondition(model.restoring == nil && first.isLive)
        model.show(nil)
        second.view.send(txt: "read -r reply\r")
        try await wait("未进入等待") { second.isBusy }
        model.show(.projects)
        model.restore(project.id, confirmed: true)
        precondition(model.restoring == nil && second.isLive && first.isLive)
        model.show(nil)
        second.view.send(txt: "done\r")
        try await wait("测试命令未退出") { !second.isBusy }
        model.show(.projects)
        let moved = base.appendingPathComponent("moved", isDirectory: true)
        try FileManager.default.moveItem(at: child, to: moved)
        model.restore(project.id, confirmed: true)
        precondition(model.restoring == nil && model.selected === second && first.isLive && second.isLive)
        try FileManager.default.moveItem(at: moved, to: child)
        model.restore(project.id, confirmed: true)
        precondition(model.restoring == project.id && first.isLive)
        model.workspaceDidClose()
        precondition(model.restoring == nil && model.selected === second && first.isLive)
        model.moduleActions[0].action()
        model.show(.projects)
        model.restore(project.id, confirmed: true)
        try await wait("替换工作区失败") { model.restoring == nil && model.tabs.first !== first }
        precondition(!first.isLive && !second.isLive && model.tabs.count == 2 && model.deck == nil)
        precondition(model.tabs.map(\.nickname) == ["编译", "测试"] && model.selection == model.tabs[1].id)
        precondition(model.split?.fraction == 0.42 && model.activeSplit?.first == model.tabs[0].id)
        precondition(model.tabs[0].projectDirectory?.path == child.path && model.tabs.allSatisfy { $0.navigation.entries.isEmpty })
        let tail = model.selected!
        tail.view.send(txt: "for i in {1..3200}; do print 进度-$i; done\r")
        try await wait("长日志未返回提示符") { tail.result?.code == 0 && tail.hasEmptyPrompt }
        precondition(tail.view.terminal.getTopVisibleRow() == 2500 && tail.navigation.entries.isEmpty)
        model.openFind()
        model.find.query = "进度-3189"
        model.find.advance()
        precondition(model.find.summary == "已定位" && tail.view.getSelection() == "进度-3189")
        model.find.close()
        tail.view.selectAll()
        tail.navigation.inspectSelection()
        precondition(tail.navigation.notice == "请只选中一条路径")
        tail.view.selectNone()
        model.activationDidChange(isActive: false)
        let coldHost = WorkflowHost()
        coldHost.allowed = false
        saved.connect(to: coldHost)
        saved.activationDidChange(isActive: true)
        defer { saved.activationDidChange(isActive: false) }
        saved.moduleActions[0].action()
        precondition(saved.tabs.isEmpty && saved.restoring == nil)
        coldHost.allowed = true
        saved.moduleActions[0].action()
        try await wait("启动工作区没有恢复") { saved.tabs.count == 2 && saved.restoring == nil }
        precondition(saved.tabs.allSatisfy { $0.navigation.entries.isEmpty } && saved.selected === saved.tabs[1])
        saved.activationDidChange(isActive: false)
        saved.activationDidChange(isActive: true)
        saved.moduleActions.first { $0.id == "single" }?.action()
        precondition(saved.tabs.count == 1 && saved.launchProject == project)
        saved.restoreDefaults()
        precondition(saved.options.projects == [project] && saved.launchProject == nil)
        saved.removeProject(project.id)
        precondition(saved.options.projects.isEmpty && saved.tabs.allSatisfy(\.isLive))
        print("项目工作区检查通过 · 真实目录、启动授权、分屏顺序和比例、停用与关窗撤销、忙碌与缺失目录保护、恢复不执行命令")
    }
}
