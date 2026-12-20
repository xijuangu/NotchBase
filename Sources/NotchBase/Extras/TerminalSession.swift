import AppKit
import SwiftUI
@preconcurrency import SwiftTerm

/// 一个标签保存一个原生终端和一个子进程。临时拆下视图不会结束会话。
@MainActor
final class TerminalSession: Identifiable, ObservableObject, @preconcurrency TerminalViewDelegate, @preconcurrency LocalProcessDelegate {
    let id = UUID()
    let folder: URL
    let view: TerminalSurface
    private(set) var status: Int32?
    private var process: LocalProcess?
    private(set) var directory: String
    private(set) var hasOutput = false
    private var receivedPrompt = false
    var isSelected = false
    var onUpdate: (() -> Void)?
    var onFinish: ((Result) -> Void)?
    private let activity = TerminalActivity()
    private var began: ContinuousClock.Instant?
    private(set) var result: Result?
    var isBusy: Bool { began != nil }
    private(set) var alertOnce = false
    var canTrack: Bool { activity.available && isLive }

    struct Result {
        let code: Int32
        let duration: Duration
        var time: String {
            let seconds = duration.components.seconds
            if seconds >= 60 { return "\(seconds / 60)m \(seconds % 60)s" }
            if seconds > 0 { return "\(seconds)s" }
            let ms = duration.components.attoseconds / 1_000_000_000_000_000
            return ms < 1 ? "<1 ms" : "\(ms) ms"
        }
        var label: String { (code == 0 ? "完成" : "退出码 \(code)") + " · " + time }
    }

    func toggleAlert() {
        guard canTrack else { return }
        alertOnce.toggle()
        onUpdate?()
    }

    private func track(_ bytes: ArraySlice<UInt8>) {
        guard isLive else { return }
        let ready = activity.available
        guard let event = activity.receive(bytes) else {
            if ready != activity.available { onUpdate?() }
            return
        }
        switch event {
        case .started:
            began = .now
            result = nil
        case .finished(let code):
            guard let began else { return }
            let completed = Result(code: code, duration: began.duration(to: .now))
            self.began = nil
            result = completed
            onFinish?(completed)
            alertOnce = false
        }
        onUpdate?()
    }

    @Published private(set) var grid = ""
    private var gridPending = false
    var isLive: Bool { process != nil }
    var directoryName: String { (directory as NSString).lastPathComponent }
    private(set) var nickname = ""
    var displayName: String { nickname.isEmpty ? directoryName : nickname }
    func rename(_ value: String) {
        let pieces = value.components(separatedBy: CharacterSet.controlCharacters.union(.newlines))
        nickname = String(pieces.joined(separator: " ").trimmingCharacters(in: .whitespaces).prefix(24))
        onUpdate?()
    }

    var abbreviatedPath: String { Self.abbreviate(directory) }
    static func abbreviate(_ directory: String) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        if directory == home { return "~" }
        return directory.hasPrefix(home + "/") ? "~" + directory.dropFirst(home.count) : directory
    }

    func markRead() { hasOutput = false }

    init?(folder: URL, size: Int, theme: TerminalTheme) {
        guard Self.accepts(folder) else { return nil }
        self.folder = folder
        directory = folder.path
        var options = TerminalOptions.default
        options.scrollback = 2500
        options.cursorStyle = .steadyBar
        view = TerminalSurface(frame: NSRect(x: 0, y: 0, width: 720, height: 334),
                               font: Self.font(size), options: options)
        view.fontSmoothing = false
        view.lineSpacing = 1.17
        theme.palette.apply(to: view)
        grid = "\(view.terminal.cols) × \(view.terminal.rows)"
        view.terminalDelegate = self
        let child = LocalProcess(delegate: self)
        process = child
        let env = Self.environment(ProcessInfo.processInfo.environment)
        view.terminal.registerOscHandler(code: TerminalActivity.oscCode) { [weak self] in self?.track($0) }
        child.startProcess(executable: "/bin/zsh", args: activity.arguments, environment: activity.environment(env),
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
                   "SHELL=/bin/zsh", "TERM_PROGRAM=NotchBase", "PROMPT=%{\u{1b}]7;file://localhost%/\u{7}%}%F{blue}%1~%f %(?.%F{cyan}.%F{red})❯%f ",
                   "PATH=/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"]
        for key in ["HOME", "USER", "LOGNAME", "TMPDIR"] {
            if let value = input[key] { env.append(key + "=" + value) }
        }
        return env
    }

    private func stopTracking() {
        activity.close()
        began = nil
        alertOnce = false
    }

    func close() {
        stopTracking()
        view.onActivate = nil
        view.wantsFocus = nil
        onUpdate = nil
        onFinish = nil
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
        stopTracking()
        status = exitCode.map { $0 & 0x7f == 0 ? ($0 >> 8) & 0xff : 128 + ($0 & 0x7f) }
        process = nil
        onUpdate?()
    }

    func getWindowSize() -> winsize {
        winsize(ws_row: UInt16(clamping: view.terminal.rows), ws_col: UInt16(clamping: view.terminal.cols),
                ws_xpixel: 0, ws_ypixel: 0)
    }

    func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {
        // AppKit 可能正在布局。合并本轮调整，仅在下一轮刷新状态栏。
        if !gridPending {
            gridPending = true
            Task { @MainActor [weak self] in
                guard let self else { return }
                gridPending = false
                let value = "\(view.terminal.cols) × \(view.terminal.rows)"
                if grid != value { grid = value }
            }
        }
        guard let child = process, child.running, child.childfd >= 0 else { return }
        var size = getWindowSize()
        _ = PseudoTerminalHelpers.setWinSize(masterPtyDescriptor: child.childfd, windowSize: &size)
    }

    func send(source: TerminalView, data: ArraySlice<UInt8>) {
        guard let child = process, child.running else { return }
        child.send(data: data)
    }

    func dataReceived(slice: ArraySlice<UInt8>) {
        if receivedPrompt && !isSelected && !hasOutput && !slice.isEmpty {
            hasOutput = true
            onUpdate?()
        }
        view.feed(byteArray: slice)
    }
    func setTerminalTitle(source: TerminalView, title: String) {}
    // zsh 提示符直接报告本地路径，保留空格、# 和 %。这里只用于显示，不用于启动进程。
    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {
        guard let value = directory, let prefix = ["file://localhost", "file://"].first(where: {
            value.hasPrefix($0 + "/")
        }) else { return }
        let path = String(value.dropFirst(prefix.count))
        guard path.utf8.count <= 4096, path.rangeOfCharacter(from: .controlCharacters) == nil else { return }
        receivedPrompt = true
        guard self.directory != path else { return }
        self.directory = path
        onUpdate?()
    }
    func scrolled(source: TerminalView, position: Double) {}
    func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}
    func requestOpenLink(source: TerminalView, link: String, params: [String: String]) {}
    // OSC 52 只涉及终端程序发来的请求。用户按下 ⌘C、⌘V 仍然可用。
    func clipboardRead(source: TerminalView) -> Data? { nil }
    func clipboardCopy(source: TerminalView, content: Data) {}
}

final class TerminalSurface: TerminalView {
    var wantsFocus: (() -> Bool)?
    var onActivate: (() -> Void)?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.appearance = appearance
        if let window, window.attachedSheet == nil, wantsFocus?() == true {
            window.makeFirstResponder(self)
        }
    }

    override func mouseDown(with event: NSEvent) {
        if let window, window.attachedSheet == nil, window.makeFirstResponder(self) {
            onActivate?()
        }
        super.mouseDown(with: event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        guard window?.firstResponder === self else { return false }
        if flags == .command {
            switch event.charactersIgnoringModifiers {
            case "c": if selectionActive { copy(self) }
            case "v": paste(self)
            case "a": selectAll(self)
            default: return super.performKeyEquivalent(with: event)
            }
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func paste(_ sender: Any) {
        guard let target = window, wantsFocus?() == true,
              let text = NSPasteboard.general.string(forType: .string), !text.isEmpty else { return }
        let clean = Self.plainPaste(text)
        if clean.contains(where: \.isNewline) {
            let alert = NSAlert()
            alert.messageText = "粘贴多行内容？"
            alert.informativeText = "换行可能立即执行命令。只粘贴你信任的内容。"
            alert.addButton(withTitle: "取消")
            alert.addButton(withTitle: "粘贴")
            // 确认时切换应用可能已经收起下拉窗口，拒绝向隐藏或已换焦点的会话发送文本。
            guard alert.runModal() == .alertSecondButtonReturn,
                  window === target, target.isVisible, !target.ignoresMouseEvents, wantsFocus?() == true else { return }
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
