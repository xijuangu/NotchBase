import AppKit
import SwiftUI
import SwiftTerm

@MainActor
private final class TerminalHost: ModuleHost {
    var allows = false
    var closes = 0
    var alerts: [Duration] = []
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
    func reveal(for duration: Duration) -> Bool { alerts.append(duration); return true }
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
        precondition(!terminal.workspaceDropsFromTop && !terminal.options.alertLongCommands && terminal.options.profiles.isEmpty)
        precondition(terminal.saveProfile(named: " 项目 A  ") && !terminal.saveProfile(named: "项目 a"))
        precondition(!terminal.saveProfile(named: " ") && !terminal.saveProfile(named: "换\n行"))
        precondition(!terminal.saveProfile(named: String(repeating: "名", count: 21)))
        let profile = terminal.options.profiles.first!
        precondition(profile.name == "项目 A")
        for index in 2...6 { precondition(terminal.saveProfile(named: "项目 \(index)")) }
        precondition(!terminal.saveProfile(named: "超出限制"))
        terminal.restoreDefaults()
        precondition(terminal.options.profiles.count == 6)
        precondition(terminal.applyProfile(profile.id))
        for other in terminal.options.profiles.dropFirst() { precondition(terminal.removeProfile(other.id)) }
        precondition(!terminal.removeProfile(UUID()) && !terminal.applyProfile(UUID()))
        let missing = TerminalProfile(name: "失效目录", folder: folder.appendingPathComponent("missing"), theme: .paper, fontSize: 19)
        terminal.options.profiles.append(missing)
        let before = terminal.options
        precondition(!terminal.applyProfile(missing.id) && terminal.options == before)
        precondition(terminal.removeProfile(missing.id))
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
            for _ in 0..<190 {
                if condition() { return }
                try await Task.sleep(for: .milliseconds(40))
            }
            fatalError(error)
        }
        let placement = WorkspacePlacement(screenFrame: NSRect(x: 0, y: 0, width: 1400, height: 900),
            visibleFrame: NSRect(x: 0, y: 60, width: 1400, height: 810), safeTop: 35, pinned: false)
        terminal.options.dropsFromTop = true
        let drop = ModuleEditor(workspacePlacement: { placement }).makePanel(title: "下拉",
            content: AnyView(Text("下拉")), workspace: terminal)
        precondition(drop.hidesOnDeactivate && !drop.styleMask.contains(.miniaturizable))
        precondition(drop.level == .normal && drop.frame.maxY == 849)
        precondition(TerminalModule(defaults: prefs).workspaceDropsFromTop)
        drop.close()
        let small = WorkspacePlacement(screenFrame: NSRect(x: 0, y: 0, width: 1280, height: 720),
            visibleFrame: NSRect(x: 0, y: 64, width: 1280, height: 630), safeTop: 0, pinned: true)
        let pinned = ModuleEditor(workspacePlacement: { small }).makePanel(title: "小屏",
            content: host.editor!, workspace: terminal)
        pinned.setFrameOrigin(NSPoint(x: -7000, y: -7000))
        pinned.layoutIfNeeded()
        try await waitFor({ first.view.window === pinned && first.view.frame.height == 175 }, "小屏应留出完整标题栏与状态栏")
        precondition(pinned.frame.height == 264)
        pinned.contentViewController = nil
        pinned.contentView = nil
        pinned.close()
        terminal.options.dropsFromTop = false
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
        terminal.workspaceDidClose()
        precondition(!terminal.workspaceOpen && terminal.moduleActions.contains { $0.id == "alternate" })
        host.editor = nil
        try await waitFor({ first.view.window == nil }, "未从原窗口分离")
        first.view.send(txt: "printf 'kept=%d\\n' $((34*38))\r")
        try await waitFor({ transcript(first).contains("kept=1292") }, "关窗后未保留会话")
        open.action()
        precondition(terminal.workspaceOpen && !terminal.moduleActions.contains { $0.id == "alternate" })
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
        try await waitFor({ first.canTrack && first.result?.code == 0 }, "未获取命令状态")
        precondition(key("a", [.option, .command]) && first.alertOnce)
        let count = host.alerts.count
        first.view.send(txt: "false\r")
        try await waitFor({ first.result?.code == 1 && !first.alertOnce }, "非零状态或一次提醒错误")
        precondition(host.alerts.count == count + 1 && host.alerts.last == .seconds(4))
        first.view.send(txt: "true\r")
        try await waitFor({ first.result?.code == 0 }, "命令退出状态未更新")
        precondition(host.alerts.count == count + 1)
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
        precondition(key("d"))
        let peer = terminal.selected!
        precondition(peer !== first && peer.folder == folder && terminal.activeSplit?.direction == .columns)
        try await waitFor({ peer.view.window === restoredWindow && first.view.window === restoredWindow &&
            restoredWindow.firstResponder === peer.view && peer.view.frame.width < size.width * 0.6 }, "分屏后焦点或列宽错误")
        precondition(key("i") && terminal.pendingRename === peer)
        terminal.pendingRename = nil
        peer.rename("  跟踪\n日志  ")
        precondition(peer.displayName == "跟踪 日志" && peer.directoryName == first.folder.lastPathComponent)
        precondition(terminal.moduleActions.contains { $0.title.contains("跟踪 日志") })
        peer.rename("")
        precondition(peer.displayName == peer.directoryName)
        // 只给离屏窗口实际命中的分隔线发事件，避免向系统或其他应用合成鼠标输入。
        func resize(at point: NSPoint, to end: NSPoint, clicks: Int = 1) {
            guard let frame = restoredWindow.contentView?.superview, let handle = frame.hitTest(point) else {
                fatalError("分隔线未命中")
            }
            func mouse(_ kind: NSEvent.EventType, _ location: NSPoint) -> NSEvent {
                NSEvent.mouseEvent(with: kind, location: location, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: restoredWindow.windowNumber,
                    context: nil, eventNumber: 1, clickCount: clicks, pressure: 1)!
            }
            handle.mouseDown(with: mouse(.leftMouseDown, point))
            if point != end { handle.mouseDragged(with: mouse(.leftMouseDragged, end)) }
            handle.mouseUp(with: mouse(.leftMouseUp, end))
        }
        resize(at: NSPoint(x: 380, y: 180), to: NSPoint(x: 440, y: 180))
        try await waitFor({ first.view.frame.width > 400 && peer.view.frame.width < 300 }, "左右拖动分隔线无效")
        let handlePoint = NSPoint(x: 440, y: 180)
        resize(at: handlePoint, to: handlePoint, clicks: 2)
        try await waitFor({ first.view.frame.width == peer.view.frame.width }, "双击未恢复均分")
        let frameBefore = first.view.convert(first.view.bounds, to: nil)
        precondition(frameBefore.minX < peer.view.convert(peer.view.bounds, to: nil).minX)
        precondition(key("f"))
        try await waitFor({ restoredWindow.firstResponder is NSTextView }, "分屏查找未获焦点")
        terminal.find.query = "只属于右侧"
        let event = NSEvent.mouseEvent(with: .leftMouseDown, location: NSPoint(x: frameBefore.midX, y: frameBefore.midY),
                      modifierFlags: [], timestamp: 0, windowNumber: restoredWindow.windowNumber,
                      context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
        first.view.mouseDown(with: event)
        try await Task.sleep(for: .milliseconds(160))
        precondition(terminal.selected === first && !terminal.find.isVisible && terminal.find.query.isEmpty)
        precondition(restoredWindow.firstResponder === first.view && first.view.convert(first.view.bounds, to: nil) == frameBefore)
        precondition(key("]") && restoredWindow.firstResponder === peer.view)
        precondition(key("", [.option, .command], code: 123) && terminal.selected === first)
        precondition(key("D", [.command, .shift]) && terminal.activeSplit?.direction == .rows)
        try await waitFor({ first.view.frame.height < size.height * 0.6 && first.view.frame.width == size.width }, "上下分屏重排失败")
        let pair = terminal.activeSplit!
        precondition(pair.clamped(-1, extent: 300) == 96.0 / 300 && pair.clamped(2, extent: 150) == 0.5)
        // 正文高度 333，顶部 40、底部 32，分隔线中心约为窗口坐标 y=198。
        resize(at: NSPoint(x: 350, y: 198), to: NSPoint(x: 350, y: 165))
        try await waitFor({ first.view.frame.height > peer.view.frame.height }, "上下拖动分隔线无效")
        let adjusted = terminal.split!.fraction
        precondition(adjusted > 0.59 && adjusted < 0.61)
        precondition(key("\r", [.command, .shift], code: 36))
        try await waitFor({ peer.view.window == nil && first.view.frame.size == size }, "放大后未释放另一窗格")
        precondition(peer.isLive && terminal.activeSplit?.maximized == true)
        precondition(key("\r", [.command, .shift], code: 36))
        try await waitFor({ peer.view.window === restoredWindow && restoredWindow.firstResponder === first.view }, "还原时抢走焦点")
        terminal.options.folder = workspace
        precondition(terminal.applyProfile(profile.id) && terminal.options.fontSize == 16 && terminal.options.theme == .midnight)
        precondition(first.directoryName == "terminal-tests" && peer.folder == folder && peer.isLive)
        precondition(terminal.removeProfile(profile.id))
        terminal.options.fontSize = 14
        terminal.options.folder = workspace
        precondition(key("t"))
        guard let second = terminal.selected else { fatalError() }
        precondition(first !== second && first.isLive && second.folder == workspace)
        precondition(terminal.activeSplit == nil && terminal.split?.fraction == adjusted && !terminal.canCreate)
        precondition(key("2") && terminal.selected === peer && terminal.visibleSessions.count == 2)
        terminal.end(peer)
        precondition(terminal.selected === first && terminal.split == nil && second.isLive && !peer.isLive)
        terminal.select(second)
        terminal.newSession()
        let third = terminal.selected!
        terminal.newSession()
        precondition(terminal.tabs.count == 3 && !terminal.canCreate)
        terminal.divide(.columns, with: second)
        precondition(terminal.selected === second && terminal.partner(of: second) === third)
        terminal.split = nil
        precondition(key("1") && terminal.selected === first)
        precondition(key("\t", .control, code: 48) && terminal.selected === second)
        first.view.send(txt: "printf 'background=%d\\n' 177\r")
        try await waitFor({ first.hasOutput }, "后台输出未标记")
        precondition(key("\t", [.control, .shift], code: 48) && terminal.selected === first)
        // 分屏缩短可见区。原始输出可能已经进入滚动历史，检查完整缓冲和新输出。
        precondition(!first.hasOutput)
        let history = String(decoding: first.view.terminal.getBufferAsData(), as: UTF8.self)
        precondition(history.contains("pty=3293") && history.contains("kept=1292"), "分屏后丢失早期输出")
        try await waitFor({ transcript(first).contains("background=177") }, "未显示新输出")
        try await waitFor({ first.view.window === restoredWindow }, "标签切换后未恢复")
        terminal.options.alertLongCommands = true
        precondition(TerminalModule(defaults: prefs).options.alertLongCommands)
        second.view.send(txt: "sleep 5.1; false\r")
        try await waitFor({ second.isBusy }, "未记录后台任务")
        try await waitFor({ second.result?.code == 1 }, "长命令未报告失败")
        precondition(host.alerts.count == count + 2 && terminal.selected === first)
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
        print("终端检查通过 · 拒绝未授权启动、本地 PTY、中文与空格目录、失效目录重试、关窗运行及重连、分屏、拖动与均分、鼠标与键盘焦点、配置档案、单次与长任务提醒、下拉窗、上限、配色与缩放、查找、目录与后台输出、退出码、进程回收和停用清理")
    }
}
