import AppKit
import SwiftUI
@preconcurrency import SwiftTerm

/// 一个标签保存一个原生终端和一个子进程。临时拆下视图不会结束会话。
@MainActor
final class TerminalSession: Identifiable, @preconcurrency TerminalViewDelegate, @preconcurrency LocalProcessDelegate {
    let id = UUID()
    let number: Int
    let folder: URL
    let view: TerminalSurface
    private(set) var status: Int32?
    private var process: LocalProcess?
    var onExit: (() -> Void)?
    var isLive: Bool { process != nil }
    var directoryName: String { folder.lastPathComponent.isEmpty ? "/" : folder.lastPathComponent }

    init?(number: Int, folder: URL, size: Int) {
        guard Self.accepts(folder) else { return nil }
        self.number = number
        self.folder = folder
        var options = TerminalOptions.default
        options.scrollback = 2500
        view = TerminalSurface(frame: NSRect(x: 0, y: 0, width: 720, height: 334),
                               font: Self.font(size), options: options)
        view.nativeBackgroundColor = NSColor(white: 0.062, alpha: 1)
        view.nativeForegroundColor = NSColor(white: 0.93, alpha: 1)
        view.caretColor = .systemMint
        view.selectedTextBackgroundColor = NSColor.systemTeal.withAlphaComponent(0.4)
        view.terminalDelegate = self
        let child = LocalProcess(delegate: self)
        process = child
        let env = Self.environment(ProcessInfo.processInfo.environment)
        child.startProcess(executable: "/bin/zsh", args: ["-f", "-i"], environment: env,
                           currentDirectory: folder.path)
        guard child.running, child.shellPid > 0 else { process = nil; return nil }
    }

    static func font(_ size: Int) -> NSFont {
        .monospacedSystemFont(ofSize: CGFloat(max(11, min(19, size))), weight: .regular)
    }

    static func accepts(_ url: URL) -> Bool {
        guard url.isFileURL, url.host == nil || url.host == "" || url.host == "localhost" else { return false }
        var directory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &directory)
            && directory.boolValue && FileManager.default.isExecutableFile(atPath: url.path)
    }

    /// 仅传递交互式 shell 需要的变量，避免继承宿主进程中的发布凭据。
    static func environment(_ input: [String: String]) -> [String] {
        var env = ["TERM=xterm-256color", "COLORTERM=truecolor", "LANG=en_US.UTF-8",
                   "SHELL=/bin/zsh", "TERM_PROGRAM=NotchBase", "PROMPT=%F{cyan}%1~%f %F{green}❯%f ",
                   "PATH=/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"]
        for key in ["HOME", "USER", "LOGNAME", "TMPDIR"] {
            if let value = input[key] { env.append(key + "=" + value) }
        }
        return env
    }

    func close() {
        guard let child = process else { return }
        process = nil
        view.terminalDelegate = nil
        let pid = child.shellPid
        // 交互式 zsh 可能忽略 SIGTERM，只向本会话仍在运行的子进程发送挂断信号。
        guard pid > 0 else { return }
        if child.running {
            _ = Darwin.kill(pid, SIGHUP)
            child.terminate()
        }
        // PTY 可能先收到 EOF，退出通知尚未到达。无论谁先结束，都在后台等候子进程回收。
        DispatchQueue.global(qos: .utility).async {
            var code: Int32 = 0
            while waitpid(pid, &code, 0) < 0 && errno == EINTR {}
        }
    }

    func processTerminated(_ source: LocalProcess, exitCode: Int32?) {
        guard source === process else { return }
        status = exitCode.map { $0 & 0x7f == 0 ? ($0 >> 8) & 0xff : 128 + ($0 & 0x7f) }
        process = nil
        onExit?()
    }

    func getWindowSize() -> winsize {
        winsize(ws_row: UInt16(clamping: view.terminal.rows), ws_col: UInt16(clamping: view.terminal.cols),
                ws_xpixel: 0, ws_ypixel: 0)
    }

    func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {
        guard let child = process, child.running, child.childfd >= 0 else { return }
        var size = getWindowSize()
        _ = PseudoTerminalHelpers.setWinSize(masterPtyDescriptor: child.childfd, windowSize: &size)
    }

    func send(source: TerminalView, data: ArraySlice<UInt8>) {
        guard let child = process, child.running else { return }
        child.send(data: data)
    }

    func dataReceived(slice: ArraySlice<UInt8>) { view.feed(byteArray: slice) }
    func setTerminalTitle(source: TerminalView, title: String) {}
    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
    func scrolled(source: TerminalView, position: Double) {}
    func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}
    func requestOpenLink(source: TerminalView, link: String, params: [String: String]) {}
    // OSC 52 只涉及终端程序发来的请求。用户按下 ⌘C、⌘V 仍然可用。
    func clipboardRead(source: TerminalView) -> Data? { nil }
    func clipboardCopy(source: TerminalView, content: Data) {}
}

final class TerminalSurface: TerminalView {
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.makeFirstResponder(self)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if flags == .command {
            switch event.charactersIgnoringModifiers {
            case "c": if selectionActive { copy(self) }
            case "v": paste(self)
            case "a": selectAll(self)
            case "w": window?.performClose(nil)
            default: return super.performKeyEquivalent(with: event)
            }
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func paste(_ sender: Any) {
        guard let text = NSPasteboard.general.string(forType: .string), !text.isEmpty else { return }
        let clean = Self.plainPaste(text)
        if clean.contains(where: \.isNewline) {
            let alert = NSAlert()
            alert.messageText = "粘贴多行内容？"
            alert.informativeText = "换行可能立即执行命令。只粘贴你信任的内容。"
            alert.addButton(withTitle: "取消")
            alert.addButton(withTitle: "粘贴")
            guard alert.runModal() == .alertSecondButtonReturn else { return }
        }
        if terminal.bracketedPasteMode {
            send(txt: "\u{1b}[200~" + clean + "\u{1b}[201~")
        } else {
            send(txt: clean)
        }
    }

    static func plainPaste(_ text: String) -> String {
        String(text.unicodeScalars.filter {
            !CharacterSet.controlCharacters.contains($0) || $0 == "\t" || $0 == "\n" || $0 == "\r"
        })
    }
}

struct EmbeddedTerminal: NSViewRepresentable {
    let session: TerminalSession
    func makeNSView(context: Context) -> TerminalSurface {
        session.view
    }
    func updateNSView(_ nsView: TerminalSurface, context: Context) {}
}
