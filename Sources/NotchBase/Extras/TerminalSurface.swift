import AppKit
import SwiftUI
@preconcurrency import SwiftTerm

final class TerminalSurface: TerminalView {
    weak var session: TerminalSession?
    private let drop = TerminalDrop()
    private var pendingScroll = false

    // SwiftTerm 每滚动一行都会通知 AppKit。只合并滚动条刷新，字节解析和用户滚动保持同步。
    override func scrolled(source: Terminal, yDisp: Int) {
        guard !pendingScroll else { return }
        pendingScroll = true
        DispatchQueue.main.async { [weak self] in self?.flushScroll() }
    }

    private func flushScroll() {
        pendingScroll = false
        super.scrolled(source: terminal, yDisp: terminal.getTopVisibleRow())
    }
    var interactionsSuspended = false {
        didSet {
            isHidden = interactionsSuspended
            if interactionsSuspended { resetDrop() }
            registerFilesIfNeeded()
        }
    }
    var allowsFileDrops = true {
        didSet {
            if !allowsFileDrops { resetDrop() }
            registerFilesIfNeeded()
        }
    }

    private func registerFilesIfNeeded() {
        if allowsFileDrops && !interactionsSuspended && window != nil { registerForDraggedTypes([.fileURL]) }
        else { unregisterDraggedTypes() }
    }
    private var pathClick: NSPoint?
    var wantsFocus: (() -> Bool)?
    var onActivate: (() -> Void)?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        pathClick = nil
        if window == nil { resetDrop() }
        registerFilesIfNeeded()
        window?.appearance = appearance
        if let window, window.attachedSheet == nil, wantsFocus?() == true {
            window.makeFirstResponder(self)
        }
    }

    private func activatePane() -> Bool {
        guard !interactionsSuspended, let window, !window.ignoresMouseEvents, window.attachedSheet == nil,
              window.makeFirstResponder(self) else { return false }
        onActivate?()
        return wantsFocus?() == true
    }

    override func mouseDown(with event: NSEvent) {
        guard !interactionsSuspended else { return }
        let point = convert(event.locationInWindow, from: nil)
        let focused = activatePane()
        pathClick = nil
        if focused, event.modifierFlags.intersection([.command, .control, .shift, .option]) == .command,
           !hasMarkedText(), !terminal.isCurrentBufferAlternate, terminal.mouseMode == .off {
            pathClick = point
            return
        }
        super.mouseDown(with: event)
    }

    override func mouseDragged(with event: NSEvent) {
        if pathClick == nil { super.mouseDragged(with: event) }
    }

    override func mouseUp(with event: NSEvent) {
        guard let start = pathClick else { super.mouseUp(with: event); return }
        pathClick = nil
        let end = convert(event.locationInWindow, from: nil)
        if hypot(start.x - end.x, start.y - end.y) < 4, wantsFocus?() == true {
            session?.navigation.inspect(at: end)
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard !terminal.isCurrentBufferAlternate, terminal.mouseMode == .off, activatePane() else {
            return super.menu(for: event)
        }
        let menu = super.menu(for: event)?.copy() as? NSMenu ?? NSMenu()
        if menu.items.isEmpty {
            menu.addItem(withTitle: "复制", action: #selector(copy(_:)), keyEquivalent: "c").target = self
            menu.addItem(withTitle: "粘贴", action: #selector(paste(_:)), keyEquivalent: "v").target = self
            menu.addItem(withTitle: "全选", action: #selector(selectAll(_:)), keyEquivalent: "a").target = self
        }
        menu.addItem(.separator())
        let point = convert(event.locationInWindow, from: nil)
        if let tab = session, let id = commandID(at: point, in: tab) {
            for (title, action) in [("复制这条命令", #selector(copyCommand(_:))), ("仅复制这条命令的输出", #selector(copyOutput(_:)))] {
                let button = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
                button.target = self
                button.tag = id
            }
            menu.addItem(.separator())
        }
        let item = NSMenuItem(title: selectionActive ? "识别选中路径" : "识别此处路径",
                              action: #selector(checkPath(_:)), keyEquivalent: "")
        item.target = self
        item.representedObject = NSValue(point: point)
        menu.addItem(item)
        return menu
    }

    /// 菜单仅持有稳定的命令编号。等用户点击操作时才重新核验边界并读取内容。
    private func commandID(at point: NSPoint, in tab: TerminalSession) -> Int? {
        guard tab.navigation.enabled, bounds.contains(point) else { return nil }
        let row = terminal.getTopVisibleRow() + Int((bounds.height - point.y) / cell.height)
        guard let entry = tab.navigation.entries.first(where: { $0.row <= row }),
              let range = tab.navigation.marks.blockBounds(id: entry.id, in: terminal),
              row < range.end.row || (row == range.end.row && range.end.col > 0) else { return nil }
        return entry.id
    }

    @objc private func copyCommand(_ item: NSMenuItem) {
        guard validateUserInterfaceItem(item), let session else { return }
        session.navigation.message(session.copyBlock(item.tag, part: .command))
    }

    @objc private func copyOutput(_ item: NSMenuItem) {
        guard validateUserInterfaceItem(item), let session else { return }
        session.navigation.message(session.copyBlock(item.tag, part: .output))
    }

    override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        if item.action == #selector(checkPath(_:)) || item.action == #selector(copyCommand(_:)) ||
            item.action == #selector(copyOutput(_:)) {
            return wantsFocus?() == true && !hasMarkedText() && !terminal.isCurrentBufferAlternate && terminal.mouseMode == .off
        }
        return super.validateUserInterfaceItem(item)
    }

    @objc private func checkPath(_ item: NSMenuItem) {
        guard validateUserInterfaceItem(item) else { return }
        if selectionActive {
            session?.navigation.inspectSelection()
        } else if let point = (item.representedObject as? NSValue)?.pointValue {
            session?.navigation.inspect(at: point)
        }
    }

    /// 文件插入仅限本地 zsh 提示符，不能把路径交给密码框、交互程序或输入法组合区。
    var acceptsPaths: Bool {
        guard !interactionsSuspended, let session, session.canTrack, !session.isBusy, let window,
              !window.ignoresMouseEvents, window.attachedSheet == nil,
              !terminal.isCurrentBufferAlternate, terminal.mouseMode == .off, !hasMarkedText() else { return false }
        if let editor = window.firstResponder as? NSTextInputClient, editor.hasMarkedText() { return false }
        return true
    }

    func insertAtPrompt(_ text: String) -> Bool {
        guard acceptsPaths, activatePane(), acceptsPaths else { return false }
        sendPaste(text)
        return true
    }

    private func resetDrop() {
        drop.reset()
        session?.navigation.target(false)
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        draggingUpdated(sender)
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard allowsFileDrops, acceptsPaths else { resetDrop(); return [] }
        let operation = drop.update(sender, in: self)
        session?.navigation.target(operation == .copy)
        return operation
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard allowsFileDrops, acceptsPaths, drop.prepare(sender, in: self) else { resetDrop(); return false }
        return true
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        defer { resetDrop() }
        guard allowsFileDrops, acceptsPaths else { return false }
        return drop.perform(sender, in: self, insert: insertAtPrompt)
    }

    override func draggingExited(_ sender: NSDraggingInfo?) { resetDrop() }
    override func concludeDragOperation(_ sender: NSDraggingInfo?) { resetDrop() }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        guard !interactionsSuspended, window?.firstResponder === self else { return false }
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
        sendPaste(clean)
    }

    private func sendPaste(_ clean: String) {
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
