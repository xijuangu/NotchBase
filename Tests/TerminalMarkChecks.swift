import Foundation
import SwiftTerm

/// 无窗口、无子进程。就地向真实 SwiftTerm 输入提示符和模拟的命令生命周期。
@main
@MainActor
enum TerminalMarkChecks {
    @MainActor
    private final class Shell {
        let headless: HeadlessTerminal
        var terminal: Terminal { headless.terminal }
        let marks = TerminalMarks()
        let prompt = "\u{1b}]133;P;k=i\u{7}\u{1b}]7;file://localhost/sample\u{7}\u{1b}[34mtest\u{1b}[0m ❯ \u{1b}]133;B\u{7}"

        init(cols: Int = 32, rows: Int = 6, scrollback: Int = 1000) {
            headless = HeadlessTerminal(options: .init(cols: cols, rows: rows, scrollback: scrollback)) { _ in }
        }

        func execute(_ command: String, _ code: Int32, directory: String = "/sample") {
            terminal.feed(text: prompt + command + "\r\n")
            marks.start(in: terminal, directory: directory)
            terminal.feed(text: "\u{1b}]133;C\u{7}")
            marks.finish(code)
        }
    }

    static func main() {
        navigation()
        reflow()
        scrollback()
        reset()
        print("命令定位通过 · 多行、失败导航、重排、清屏、回滚淘汰、备用屏幕、条目上限和过期目标")
    }

    private static func navigation() {
        let shell = Shell(), t = shell.terminal, marks = shell.marks
        marks.start(in: t, directory: "/missing")
        marks.finish(1)
        precondition(marks.entries(in: t).isEmpty)
        let before = Date()
        shell.execute("false", 1, directory: "/项目 甲")
        shell.execute("true", 0)
        shell.execute("printf 'a\r\nb'", 7)
        t.feed(text: shell.prompt + "true\r\n")
        marks.start(in: t, directory: "/sample")
        let active = marks.entries(in: t)
        precondition(active.map(\.id) == [4, 3, 2, 1])
        precondition(active.map(\.row) == [4, 2, 1, 0])
        precondition(active.last?.directory == "/项目 甲" && active[3].startedAt >= before)
        precondition(active[0].status == nil && !active[0].failed)
        marks.finish(0)
        marks.finish(17)
        precondition(marks.entries(in: t)[0].status == 0)
        precondition(marks.select(.previous, in: t)?.id == 4)
        precondition(marks.select(.next, in: t) == nil)
        precondition(marks.select(.previousFailure, in: t)?.id == 3)
        precondition(marks.select(.previousFailure, in: t)?.id == 1)
        precondition(marks.select(.previousFailure, in: t) == nil)
        precondition(marks.select(.nextFailure, in: t)?.id == 3)
        precondition(marks.select(.nextFailure, in: t) == nil)
        precondition(marks.select(.entry(1), in: t)?.row == 0)
        precondition(marks.select(.next, in: t)?.id == 2)
        precondition(marks.select(.lastFailure, in: t)?.status == 7)
        marks.resume()
        precondition(marks.selectedID == nil && marks.select(.previous, in: t)?.id == 4)
        t.feed(text: "\u{1b}[?1049h")
        precondition(t.isCurrentBufferAlternate && marks.entries(in: t).isEmpty)
        precondition(marks.select(.entry(2), in: t) == nil)
        marks.resized(in: t)
        t.feed(text: "\u{1b}[?1049l")
        precondition(marks.entries(in: t).count == 4)
    }

    private static func reflow() {
        let shell = Shell(cols: 36, rows: 8), t = shell.terminal, marks = shell.marks
        shell.execute(String(repeating: "a", count: 50), 0)
        shell.execute("false", 5)
        let initial = marks.entries(in: t)
        let target = t.bufferLine(atRow: initial[0].row)
        t.resize(cols: 18, rows: 6)
        marks.resized(in: t)
        let narrow = marks.entries(in: t)
        precondition(narrow.count == 2 && narrow[0].row > initial[0].row)
        precondition(t.bufferLine(atRow: narrow[0].row) === target)
        t.resize(cols: 36, rows: 8)
        marks.resized(in: t)
        t.softReset()
        let wide = marks.entries(in: t)
        precondition(wide.map(\.id) == [2, 1] && t.bufferLine(atRow: wide[0].row) === target)
        precondition(marks.select(.lastFailure, in: t)?.id == 2)
    }

    private static func scrollback() {
        let shell = Shell(rows: 4, scrollback: 4), t = shell.terminal, marks = shell.marks
        for index in 1...11 { shell.execute("test", index == 1 ? 2 : 0) }
        precondition(t.buffer.totalLinesTrimmed > 0)
        let remaining = marks.entries(in: t)
        precondition(remaining.map(\.id) == [11, 10, 9, 8, 7, 6, 5])
        precondition(remaining.map(\.row) == [6, 5, 4, 3, 2, 1, 0])
        precondition(marks.select(.lastFailure, in: t) == nil)
        precondition(marks.select(.entry(1), in: t) == nil)
        t.buffer.yDisp = 2
        precondition(marks.select(.previous, in: t)?.row == 1)
        marks.resume()
        precondition(marks.select(.next, in: t)?.row == 3)
        t.clearScrollback()
        precondition(marks.entries(in: t).map(\.id) == [11, 10, 9])
        precondition(marks.selectedID == nil)
        t.feed(text: String(repeating: "output\r\n", count: 20))
        precondition(marks.entries(in: t).isEmpty)
        shell.execute("true", 0)
        precondition(marks.entries(in: t).map(\.id) == [12])
    }

    private static func reset() {
        let shell = Shell(), t = shell.terminal, marks = shell.marks
        shell.execute("false", 4)
        t.feed(text: "\u{1b}[2J\u{1b}[H" + shell.prompt)
        precondition(marks.entries(in: t).isEmpty)
        t.feed(text: "true\r\n")
        marks.start(in: t, directory: "/sample")
        marks.finish(0)
        t.resetToInitialState()
        precondition(marks.entries(in: t).isEmpty)
        for _ in 1...140 { shell.execute("test", 0) }
        let snapshot = marks.entries(in: t)
        precondition(snapshot.count == 128 && snapshot[0].id == 142)
        let stale = snapshot[0].id
        marks.clear()
        shell.execute("false", 3)
        precondition(marks.entries(in: t).count == 1)
        precondition(marks.select(.entry(stale), in: t) == nil)
    }
}
