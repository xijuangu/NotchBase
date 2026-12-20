import AppKit

/// 无需显示窗口。复用 AppKit 的视图坐标转换，模拟两个并排的终端窗格。
@MainActor
private final class DropTestWindow: NSWindow {
    var acceptsDrop = true
    override var isVisible: Bool { acceptsDrop }
}

@main
@MainActor
struct TerminalDropChecks {
    static func main() throws {
        let manager = FileManager.default
        let base = URL(fileURLWithPath: manager.currentDirectoryPath, isDirectory: true)
            .appendingPathComponent("build/drop13/test-" + UUID().uuidString, isDirectory: true)
        try manager.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: base) }

        func create(_ name: String) throws -> URL {
            let file = base.appendingPathComponent(name, isDirectory: false)
            try Data().write(to: file)
            return file
        }

        let file = try create("甲 ' $x;$(示例) `乙` # %2F ! *.txt")
        let folder = base.appendingPathComponent("目录 B", isDirectory: true)
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        let root = base.path.replacingOccurrences(of: "'", with: "'\\''")
        let first = "'\(root)/甲 '\\'' $x;$(示例) `乙` # %2F ! *.txt'"
        let second = "'\(root)/目录 B'"
        let batch = [file, folder, file]

        precondition(TerminalDrop.quotedPaths(batch) == first + " " + second)
        precondition(TerminalDrop.quotedPaths([folder, file]) == second + " " + first)
        precondition(TerminalDrop.quotedPaths([]) == nil)
        precondition(TerminalDrop.quotedPaths(Array(repeating: file, count: TerminalDrop.maxCount)) == first)
        precondition(TerminalDrop.quotedPaths(Array(repeating: file, count: TerminalDrop.maxCount + 1)) == nil)
        let long = try (0..<TerminalDrop.maxCount).map { try create(String($0) + String(repeating: "'", count: 170)) }
        precondition(TerminalDrop.quotedPaths(long) == nil)
        let missing = base.appendingPathComponent("不存在", isDirectory: false)
        let untrusted = [
            URL(string: "https://example.invalid/a")!,
            URL(string: "file://remote.invalid" + folder.path(percentEncoded: true))!,
            URL(string: "file://user@localhost" + folder.path(percentEncoded: true))!,
            URL(string: folder.absoluteString + "?query")!,
            URL(string: folder.absoluteString + "%00")!,
            missing,
            try create("隐藏\n换行"),
            try create("终端\u{1b}字符"),
            try create("Unicode\u{2028}分隔")
        ]
        for item in untrusted { precondition(TerminalDrop.quotedPaths([file, item]) == nil) }

        let application = NSApplication.shared
        application.setActivationPolicy(.prohibited)
        let sender = TestDrag()
        let board = sender.draggingPasteboard
        defer { board.releaseGlobally() }
        let window = DropTestWindow(contentRect: NSRect(x: -7000, y: -7000, width: 420, height: 230),
                                    styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let left = NSView(frame: NSRect(x: 10, y: 20, width: 190, height: 180))
        let right = NSView(frame: NSRect(x: 220, y: 20, width: 190, height: 180))
        window.contentView!.addSubview(left)
        window.contentView!.addSubview(right)
        let a = TerminalDrop()
        let b = TerminalDrop()
        sender.draggingDestinationWindow = window
        sender.draggingLocation = NSPoint(x: 60, y: 70)
        var inserts: [String] = []
        func insert(_ value: String) -> Bool { inserts.append(value); return true }
        func load(_ files: [URL]) {
            sender.draggingSequenceNumber += 1
            board.clearContents()
            precondition(board.writeObjects(files as [NSURL]))
        }
        func prepareLeft(_ files: [URL]) {
            load(files)
            precondition(a.update(sender, in: left) == .copy && a.prepare(sender, in: left))
        }

        precondition(board.setString(file.absoluteString, forType: .string))
        precondition(a.update(sender, in: left).isEmpty)
        load(batch)
        sender.draggingSourceOperationMask = .move
        precondition(a.update(sender, in: left).isEmpty)
        sender.draggingSourceOperationMask = [.copy, .move]
        precondition(a.update(sender, in: left) == .copy)
        precondition(b.update(sender, in: right).isEmpty)
        precondition(!a.perform(sender, in: left, insert: insert))
        sender.draggingLocation = NSPoint(x: 270, y: 70)
        precondition(!a.prepare(sender, in: left))
        precondition(b.update(sender, in: right) == .copy && b.prepare(sender, in: right))
        precondition(inserts.isEmpty && !a.perform(sender, in: left, insert: insert))
        sender.draggingLocation = NSPoint(x: 60, y: 70)
        precondition(b.perform(sender, in: right, insert: insert))
        precondition(!b.perform(sender, in: right, insert: insert))
        precondition(inserts == [first + " " + second])

        prepareLeft([file])
        left.isHidden = true
        precondition(!a.perform(sender, in: left, insert: insert))
        left.isHidden = false
        prepareLeft([file])
        window.acceptsDrop = false
        precondition(!a.perform(sender, in: left, insert: insert))
        window.acceptsDrop = true
        prepareLeft([file])
        board.clearContents()
        precondition(board.writeObjects([folder as NSURL]))
        precondition(!a.perform(sender, in: left, insert: insert))
        prepareLeft([folder, missing])
        precondition(!a.perform(sender, in: left, insert: insert))
        let stale = try create("已失效")
        prepareLeft([stale])
        try manager.removeItem(at: stale)
        precondition(!a.perform(sender, in: left, insert: insert))
        prepareLeft([folder])
        a.reset()
        precondition(!a.perform(sender, in: left, insert: insert))
        prepareLeft([file])
        precondition(!a.perform(sender, in: left) { _ in false })
        precondition(inserts.count == 1)
        print("终端投放检查通过 · 本地文件与目录、单引号引用、批次限制、分屏定位、过期投放")
    }
}
