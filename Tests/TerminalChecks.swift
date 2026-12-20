import AppKit
import SwiftUI
import SwiftTerm

@MainActor
private final class TerminalHost: ModuleHost {
    var allows = false
    var closes = 0
    var editor: AnyView?
    func presentEditor(title: String, content: AnyView) -> Bool {
        if allows { editor = content }
        return allows
    }
    let presenter = ModuleEditor()

    func mount(_ terminal: TerminalModule) -> EditorPanel {
        let window = presenter.makePanel(title: "测试", content: editor!, workspace: terminal)
        window.setFrameOrigin(NSPoint(x: -6000, y: -6000))
        window.setContentSize(NSSize(width: 760, height: 405))
        window.layoutIfNeeded()
        return window
    }
    func dismissEditor() { closes += 1 }
    func reveal(for duration: Duration) -> Bool { false }
}

@main
enum TerminalChecks {
    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        Task { @MainActor in
            do { try await exercise(); exit(0) }
            catch { print("终端检查失败", error); exit(1) }
        }
        app.run()
    }

    @MainActor
    private static func exercise() async throws {
        let name = "dev.notchbase.test.term." + UUID().uuidString
        let prefs = UserDefaults(suiteName: name)!
        defer { prefs.removePersistentDomain(forName: name) }
        let workspace = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("build/terminal-tests")
        let folder = workspace.appendingPathComponent("项目 甲 $test")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        struct OldOptions: Encodable { var folder: URL; var fontSize: Int }
        prefs.set(try JSONEncoder().encode(OldOptions(folder: folder, fontSize: 16)),
                  forKey: "modules.options.project-terminal")
        let terminal = TerminalModule(defaults: prefs)
        precondition(terminal.options.theme == .midnight && terminal.options.fontSize == 16 && terminal.folder == folder)
        let host = TerminalHost()
        terminal.connect(to: host)
        terminal.options.folder = folder
        terminal.options.fontSize = 14
        let restored = TerminalModule(defaults: prefs)
        precondition(restored.options == terminal.options && !restored.isEnabledByDefault)
        precondition(!TerminalSession.accepts(URL(string: "https://example.org")!))
        precondition(!TerminalSession.accepts(folder.appendingPathComponent("missing")))
        precondition(TerminalSurface.plainPaste("a\u{1b}\0\t中\n") == "a\t中\n")
        precondition(!TerminalSession.environment(["AUTH_TOKEN": "test"]).contains("AUTH_TOKEN=test"))
        terminal.newSession()
        precondition(terminal.tabs.isEmpty)
        terminal.activationDidChange(isActive: true)
        defer { terminal.activationDidChange(isActive: false) }
        let open = terminal.moduleActions.first { $0.id == "open" }!
        open.action()
        precondition(terminal.tabs.isEmpty)
        host.allows = true
        terminal.options.folder = folder.appendingPathComponent("missing")
        open.action()
        guard terminal.tabs.isEmpty, host.closes == 1, terminal.problem != nil else {
            throw NSError(domain: "目录失效后应关闭空窗口并允许重试", code: 1)
        }
        terminal.options.folder = folder
        open.action()
        guard let first = terminal.selected, first.isLive else { fatalError("未能启动终端") }
        precondition(first.clipboardRead(source: first.view) == nil && terminal.quitWarning != nil)
        func transcript(_ tab: TerminalSession) -> String {
            (0..<tab.view.terminal.rows).compactMap {
                tab.view.terminal.getLine(row: $0)?.translateToString(trimRight: true, skipNullCellsFollowingWide: true)
            }.joined(separator: "\n")
        }
        func waitFor(_ condition: () -> Bool, _ error: String) async throws {
            for _ in 0..<140 {
                if condition() { return }
                try await Task.sleep(for: .milliseconds(40))
            }
            fatalError(error)
        }
        let original = host.mount(terminal)
        try await waitFor({ first.view.window === original }, "未挂入原窗口")
        // 无网络、无写命令。用计算结果区分真实输出和终端回显。
        first.view.send(txt: "[[ -t 0 && -t 1 ]] && printf 'pty=%d\\n' $((37*89)); pwd\r")
        try await waitFor({ transcript(first).contains("pty=3293") && transcript(first).contains("项目 甲 $test") }, "未获得 PTY 或工作目录不符")
        terminal.panelVisibilityDidChange(isVisible: false)
        precondition(original.styleMask.contains(.fullSizeContentView))
        let standard = host.presenter.makePanel(title: "普通表单", content: AnyView(Text("测试")), workspace: nil)
        precondition(!standard.styleMask.contains(.fullSizeContentView))
        standard.close()
        original.contentView = nil
        original.close()
        host.editor = nil
        try await waitFor({ first.view.window == nil }, "未从原窗口分离")
        first.view.send(txt: "printf 'kept=%d\\n' $((34*38))\r")
        try await waitFor({ transcript(first).contains("kept=1292") }, "关窗后未保留会话")
        open.action()
        let restoredWindow = host.mount(terminal)
        defer { restoredWindow.contentView = nil; restoredWindow.close() }
        try await waitFor({ first.view.window === restoredWindow }, "未挂入新窗口")
        precondition(terminal.tabs.count == 1 && terminal.selected === first && first.isLive)
        precondition(transcript(first).contains("pty=3293") && transcript(first).contains("kept=1292"))
        func key(_ text: String, _ flags: NSEvent.ModifierFlags = .command, code: UInt16 = 0) -> Bool {
            let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                                         windowNumber: restoredWindow.windowNumber, context: nil, characters: text,
                                         charactersIgnoringModifiers: text, isARepeat: false, keyCode: code)!
            return restoredWindow.performKeyEquivalent(with: event)
        }
        first.view.send(txt: "cd ..; printf 'findme-%d findme-%d\\n' 12 15\r")
        try await waitFor({ first.directoryName == "terminal-tests" && transcript(first).contains("findme-12") }, "目录未随 cd 更新")
        precondition(first.folder == folder && terminal.options.folder == folder)
        first.hostCurrentDirectoryUpdate(source: first.view, directory: "file://example.org/wrong")
        precondition(first.directoryName == "terminal-tests")
        let size = first.view.frame.size
        for _ in 0..<3 {
            precondition(key("f") && terminal.find.isVisible)
            try await waitFor({ restoredWindow.firstResponder is NSTextView }, "查找框未获焦点")
            terminal.find.query = "findme-1"
            try await waitFor({ terminal.find.summary.hasSuffix("/2") }, "查找计数错误")
            let initial = terminal.find.summary
            precondition(key("g") && terminal.find.summary != initial)
            precondition(key("g", [.command, .shift]) && terminal.find.summary == initial)
            precondition(first.view.frame.size == size)
            terminal.find.close()
            try await waitFor({ restoredWindow.firstResponder === first.view }, "搜索完成后未回到终端")
            precondition(terminal.find.query.isEmpty)
        }
        for theme in TerminalTheme.allCases {
            terminal.options.theme = theme
            precondition(first.view.nativeBackgroundColor == theme.palette.native(theme.palette.surface))
            precondition(first.view.selectedTextForegroundColor == theme.palette.native(theme.palette.foreground))
            precondition(TerminalModule(defaults: prefs).options.theme == theme)
        }
        precondition(key("=") && terminal.options.fontSize == 15)
        precondition(key("-") && terminal.options.fontSize == 14)
        precondition(key("0") && terminal.options.fontSize == TerminalModule.Options().fontSize)
        precondition(first.isLive && first.view.font.pointSize == CGFloat(terminal.options.fontSize))
        terminal.options.folder = workspace
        precondition(key("t"))
        guard let second = terminal.selected else { fatalError() }
        precondition(first !== second && first.isLive && second.folder == workspace)
        terminal.newSession()
        let third = terminal.selected!
        terminal.newSession()
        precondition(terminal.tabs.count == 3 && !terminal.canCreate)
        precondition(key("1") && terminal.selected === first)
        precondition(key("\t", .control, code: 48) && terminal.selected === second)
        first.view.send(txt: "printf 'background=%d\\n' 177\r")
        try await waitFor({ first.hasOutput }, "后台输出未标记")
        precondition(key("\t", [.control, .shift], code: 48) && terminal.selected === first)
        precondition(!first.hasOutput && transcript(first).contains("pty=3293"))
        try await waitFor({ first.view.window === restoredWindow }, "标签切换后未恢复")
        terminal.requestClose(first)
        precondition(terminal.pendingClose === first && first.isLive)
        terminal.pendingClose = nil
        first.view.send(txt: "exit 7\r")
        try await waitFor({ !first.isLive }, "会话未退出")
        precondition(first.status == 7)
        terminal.end(first)
        precondition(terminal.tabs.count == 2 && terminal.selected === third)
        third.view.send(txt: "printf 'tabpid=%d;\\n' $$\r")
        func ownPID() -> pid_t? {
            let line = transcript(third)
            guard let match = line.range(of: #"tabpid=\d+;"#, options: .regularExpression) else { return nil }
            return pid_t(line[match].dropFirst(7).dropLast())
        }
        try await waitFor({ ownPID() != nil }, "未取得测试会话进程号")
        let pid = ownPID()!
        precondition(pid > 0)
        func childReaped() -> Bool {
            var info = siginfo_t()
            return waitid(P_PID, id_t(pid), &info, WEXITED | WNOHANG | WNOWAIT) == -1 && errno == ECHILD
        }
        precondition(!childReaped())
        terminal.end(third)
        precondition(!third.isLive && second.isLive)
        try await waitFor(childReaped, "关闭标签后仍有子进程未回收")
        terminal.activationDidChange(isActive: false)
        precondition(!second.isLive && terminal.tabs.isEmpty && terminal.quitWarning == nil)
        terminal.restoreDefaults()
        precondition(TerminalModule(defaults: prefs).options == .init())
        print("终端检查通过 · 拒绝未授权启动、本地 PTY、中文与空格目录、失效目录重试、关窗运行及重连、切换会话、上限、配色与缩放、查找及焦点、目录与后台输出、退出码、进程回收和停用清理")
    }
}
