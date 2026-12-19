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
    func mount() -> NSWindow {
        let rect = NSRect(x: -6000, y: -6000, width: 760, height: 405)
        let window = NSWindow(contentRect: rect, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: editor!.frame(width: rect.width, height: rect.height))
        window.contentView?.layoutSubtreeIfNeeded()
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
        let terminal = TerminalModule(defaults: prefs)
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
        let original = host.mount()
        try await waitFor({ first.view.window === original }, "未挂入原窗口")
        // 无网络、无写命令。用计算结果区分真实输出和终端回显。
        first.view.send(txt: "[[ -t 0 && -t 1 ]] && printf 'pty=%d\\n' $((37*89)); pwd\r")
        try await waitFor({ transcript(first).contains("pty=3293") && transcript(first).contains("项目 甲 $test") }, "未获得 PTY 或工作目录不符")
        terminal.panelVisibilityDidChange(isVisible: false)
        original.contentView = nil
        original.close()
        host.editor = nil
        try await waitFor({ first.view.window == nil }, "未从原窗口分离")
        first.view.send(txt: "printf 'kept=%d\\n' $((34*38))\r")
        try await waitFor({ transcript(first).contains("kept=1292") }, "关窗后未保留会话")
        open.action()
        let restoredWindow = host.mount()
        defer { restoredWindow.contentView = nil; restoredWindow.close() }
        try await waitFor({ first.view.window === restoredWindow }, "未挂入新窗口")
        precondition(terminal.tabs.count == 1 && terminal.selected === first && first.isLive)
        precondition(transcript(first).contains("pty=3293") && transcript(first).contains("kept=1292"))
        terminal.options.folder = workspace
        terminal.newSession()
        guard let second = terminal.selected else { fatalError() }
        precondition(first !== second && first.isLive && second.folder == workspace)
        terminal.newSession()
        let third = terminal.selected!
        terminal.newSession()
        precondition(terminal.tabs.count == 3 && !terminal.canCreate)
        terminal.select(first)
        precondition(terminal.selected === first && transcript(first).contains("pty=3293"))
        first.view.send(txt: "exit 7\r")
        try await waitFor({ !first.isLive }, "会话未退出")
        precondition(first.status == 7)
        terminal.end(first)
        precondition(terminal.tabs.count == 2 && terminal.selected === third)
        third.view.send(txt: "printf 'tabpid=%d;\\n' $\r")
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
        print("终端检查通过 · 拒绝未授权启动、本地 PTY、中文与空格目录、失效目录重试、关窗运行及重连、切换会话、上限、退出码、进程回收和停用清理")
    }
}
