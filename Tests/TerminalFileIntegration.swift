import AppKit
@preconcurrency import SwiftTerm

/// 只模拟可见性，绝不显示窗口。两边都使用生产环境的 TerminalSurface 和独立 zsh。
@MainActor
private final class FileIntegrationWindow: NSWindow {
    override var isVisible: Bool { true }
}

@main
@MainActor
enum TerminalFileIntegration {
    private struct Failure: Error, CustomStringConvertible {
        let description: String
        init(_ description: String) { self.description = description }
    }

    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        Task { @MainActor in
            do {
                try await exercise()
                print("终端文件集成检查通过 · 双 PTY、仅插入、字面路径、去重、忙碌与禁用拒收")
                exit(0)
            } catch {
                print("终端文件集成检查失败", error)
                exit(1)
            }
        }
        app.run()
    }

    private static func check(_ condition: Bool, _ message: String) throws {
        if !condition { throw Failure(message) }
    }

    private static func waitFor(_ message: String, until condition: () -> Bool) async throws {
        for _ in 0..<200 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(30))
        }
        throw Failure(message)
    }

    private static func transcript(_ session: TerminalSession) -> String {
        guard let screen = session.view.terminal else { return "" }
        return (0..<screen.rows).compactMap {
            screen.getLine(row: $0)?.translateToString(trimRight: true, skipNullCellsFollowingWide: true)
        }.joined()
    }

    private static func exercise() async throws {
        let manager = FileManager.default
        let folder = URL(fileURLWithPath: manager.currentDirectoryPath, isDirectory: true)
            .appendingPathComponent("build/drop13/pty-" + UUID().uuidString, isDirectory: true)
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: folder) }
        let file = folder.appendingPathComponent("文件 ' $HOME & NB_LITERAL_END.txt", isDirectory: false)
        try Data().write(to: file)

        guard let left = TerminalSession(folder: folder, size: 12, theme: .midnight) else {
            throw Failure("无法启动左侧 zsh")
        }
        defer { left.close() }
        guard let right = TerminalSession(folder: folder, size: 12, theme: .midnight) else {
            throw Failure("无法启动右侧 zsh")
        }
        defer { right.close() }

        let window = FileIntegrationWindow(contentRect: NSRect(x: -9000, y: -9000, width: 2500, height: 360),
                                           styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.contentView = nil; window.close() }
        left.isSelected = true
        left.view.wantsFocus = { [weak left] in left?.isSelected == true }
        right.view.wantsFocus = { [weak right] in right?.isSelected == true }
        left.view.onActivate = { [weak left, weak right] in left?.isSelected = true; right?.isSelected = false }
        right.view.onActivate = { [weak left, weak right] in right?.isSelected = true; left?.isSelected = false }
        left.view.frame = NSRect(x: 0, y: 0, width: 520, height: 360)
        right.view.frame = NSRect(x: 540, y: 0, width: 1960, height: 360)
        window.contentView?.addSubview(left.view)
        window.contentView?.addSubview(right.view)
        try check(window.makeFirstResponder(left.view), "左侧未获得初始焦点")
        try await waitFor("两个 zsh 提示符未就绪") { left.view.acceptsPaths && right.view.acceptsPaths }

        let sender = TestDrag()
        let board = sender.draggingPasteboard
        defer { board.releaseGlobally() }
        sender.draggingDestinationWindow = window
        sender.draggingLocation = NSPoint(x: 750, y: 190)
        try check(board.writeObjects([file, file] as [NSURL]), "无法写入测试拖放板")
        let view = right.view
        func prepareRight() throws {
            sender.draggingSequenceNumber += 1
            try check(view.draggingEntered(sender) == .copy && view.draggingUpdated(sender) == .copy,
                      "右侧未接受拖入")
            try check(view.prepareForDragOperation(sender), "右侧未准备好投放")
        }

        // 在另一窗格组字时，即使指针落在空闲窗格，投放也不能抢走候选框的焦点。
        left.view.setMarkedText("pin", selectedRange: NSRange(location: 3, length: 0),
                                replacementRange: NSRange(location: NSNotFound, length: 0))
        try check(left.view.hasMarkedText() && view.draggingEntered(sender).isEmpty &&
                      window.firstResponder === left.view, "跨窗格投放打断了组字")
        left.view.unmarkText()

        // 先输入命令前缀。只有用户主动回车后，才会出现不含格式占位符的实际路径。
        view.send(txt: "printf 'NB_PATH<%s>\\n' ")
        try await waitFor("zsh 未收到命令前缀") { transcript(right).contains("NB_PATH") }
        try check(left.view.draggingEntered(sender).isEmpty, "左侧错误接收右侧落点")
        try prepareRight()
        try check(window.firstResponder === left.view && left.isSelected, "悬停阶段不应切换焦点")
        try check(view.performDragOperation(sender), "实际投放失败")
        try check(window.firstResponder === view && right.isSelected && !left.isSelected, "落点没有取得焦点")
        try check(!view.performDragOperation(sender), "同一次投放重复插入")
        view.concludeDragOperation(sender)
        try await waitFor("路径未进入 zsh 编辑行") { transcript(right).contains("NB_LITERAL_END.txt") }
        try await Task.sleep(for: .milliseconds(150))
        let literal = "NB_PATH<" + file.path + ">"
        try check(!right.isBusy && right.result == nil && !transcript(right).contains(literal), "未回车就执行了命令")
        try check(!transcript(left).contains("NB_LITERAL_END") && left.result == nil, "路径误投左侧 PTY")
        view.send(txt: "\r")
        try await waitFor("zsh 未按原样收到带空格、单引号和美元符号的路径") {
            right.result?.code == 0 && transcript(right).contains(literal)
        }
        try check(transcript(right).components(separatedBy: literal).count == 2, "同一路径被重复传给 printf")

        // 从悬停到实际投放之间状态也可能改变，不能把路径交给正在等输入的 read。
        try prepareRight()
        view.send(txt: "read -r answer; printf 'NB_READ<%s>\\n' \"$answer\"\r")
        try await waitFor("read 未进入忙碌状态") { right.isBusy }
        try check(!view.performDragOperation(sender), "忙碌时仍接受了先前准备的投放")
        sender.draggingSequenceNumber += 1
        try check(view.draggingEntered(sender).isEmpty && !view.prepareForDragOperation(sender),
                  "等待输入期间不应接收拖入")
        view.send(txt: "safe\r")
        try await waitFor("read 输入被路径污染或未正常退出") {
            !right.isBusy && right.result?.code == 0 && transcript(right).contains("NB_READ<safe>")
        }

        try prepareRight()
        view.allowsFileDrops = false
        try check(!view.performDragOperation(sender), "禁用时没有取消已准备的投放")
        sender.draggingSequenceNumber += 1
        try check(view.draggingEntered(sender).isEmpty && !view.prepareForDragOperation(sender)
                  && !view.performDragOperation(sender), "禁用后仍接受新投放")
        left.view.send(txt: "printf 'NB_LEFT<%d>\\n' 23\r")
        try await waitFor("左侧命令行受到右侧投放影响") {
            left.result?.code == 0 && transcript(left).contains("NB_LEFT<23>")
        }
    }
}
