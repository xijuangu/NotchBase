import Foundation
import SwiftTerm

/// 无窗口地向真实 SwiftTerm 输入屏幕数据，检查命令与输出严格分离。
@main
@MainActor
enum TerminalBlockChecks {
    @MainActor
    private final class Shell {
        let headless: HeadlessTerminal
        var terminal: Terminal { headless.terminal }
        let marks = TerminalMarks()
        let prompt = "\u{1b}]133;P;k=i\u{7}项目 ❯ \u{1b}]133;B\u{7}"
        let more = "\u{1b}]133;P;k=s\u{7}quote> \u{1b}]133;B\u{7}"

        init(cols: Int = 32, rows: Int = 8, scrollback: Int = 1000) {
            headless = HeadlessTerminal(options: .init(cols: cols, rows: rows, scrollback: scrollback)) { _ in }
        }

        func start(_ command: String) {
            terminal.feed(text: prompt + command + "\r\n")
            marks.start(in: terminal, directory: "/project")
            terminal.feed(text: "\u{1b}]133;C\u{7}")
        }

        func run(_ command: String, _ output: String, status: Int32 = 0) {
            start(command)
            terminal.feed(text: output)
            marks.finish(status, in: terminal)
        }

        func block(_ id: Int) -> TerminalBlock? { marks.block(id: id, in: terminal) }
    }

    static func main() {
        boundaries()
        lines()
        reflow()
        limits()
        stale()
        print("命令块通过 · 输入和输出分离、续行与软换行、尾换行、未完成、遮盖、重排与读取上限")
    }

    private static func boundaries() {
        let shell = Shell(), t = shell.terminal
        shell.start("printf text")
        t.feed(text: "te")
        precondition(shell.block(1) == TerminalBlock(command: "printf text", output: "te", canInsert: false, commandTruncated: false, outputTruncated: false))
        // 模拟未换行输出后的 PROMPT_EOL_MARK。zsh 在填充整行后才通知命令结束。
        t.feed(text: "xt\u{1b}]133;P;k=r\u{7}\u{1b}[7m%\u{1b}[0m" + String(repeating: " ", count: 31) + "\r \r")
        shell.marks.finish(0, in: t)
        t.feed(text: "\u{1b}[J")
        shell.run("false", "", status: 1)
        shell.run("printf 'a\\nb\\n'", "\u{1b}[31ma\u{1b}[0m\r\nb\r\n")
        t.feed(text: shell.prompt + "private draft")
        precondition(shell.block(1) == TerminalBlock(command: "printf text", output: "text", canInsert: true, commandTruncated: false, outputTruncated: false))
        precondition(shell.block(2) == TerminalBlock(command: "false", output: "", canInsert: true, commandTruncated: false, outputTruncated: false))
        precondition(shell.block(3)?.output == "a\nb\n")
        precondition(shell.block(99) == nil)
        // 恰好占满所有列时，% 会落到下一行并被提示符抹掉，原行只有零宽标记。
        let full = Shell()
        let width = String(repeating: "x", count: 32)
        full.run("printf text", width + "\u{1b}]133;P;k=r\u{7}%" + String(repeating: " ", count: 31) + "\r \r")
        full.terminal.feed(text: "\u{1b}[J")
        full.run("echo text", width + "\r\n")
        precondition(full.block(1)?.output == width)
        precondition(full.block(2)?.output == width + "\n")
        let inline = Shell()
        inline.run("printf ok", "ok")
        inline.run("false", "", status: 1)
        precondition(inline.block(1)?.output == "ok" && inline.block(2)?.command == "false")
        let exited = Shell()
        exited.run("exec program", "last line", status: 7)
        precondition(exited.block(1)?.output == "last line")
    }

    private static func lines() {
        let shell = Shell()
        shell.run("printf 'one\r\n" + shell.more + "\r\n" + shell.more + "two'", "one\r\n\r\ntwo\r\n")
        precondition(shell.block(1) == TerminalBlock(command: "printf 'one\n\ntwo'", output: "one\n\ntwo\n",
                                                     canInsert: false, commandTruncated: false, outputTruncated: false))
        let text = String(repeating: "汉字 🔬 hello ", count: 8)
        shell.run("echo '" + text + "'", text + "\r\n")
        precondition(shell.block(2) == TerminalBlock(command: "echo '" + text + "'", output: text + "\n",
                                                     canInsert: true, commandTruncated: false, outputTruncated: false))
        shell.run("  echo test  ", "\r\n  test  \r\n \r\nx\ty\r\n")
        precondition(shell.block(3)?.command == "  echo test  ")
        precondition(shell.block(3)?.output == "\n  test  \n \nx       y\n")
        for control in ["", "\n", "\r", "\u{1b}", "\0", "\u{202e}", "\u{2028}"] {
            precondition(!TerminalBlock.allowsInsertion(control.isEmpty ? "" : "echo '\(control)test'"))
        }
        // 制表符移动光标，屏幕上留下未标记的空白，无法无损复原这条命令。
        shell.run("echo\ttext", "text\r\n")
        precondition(shell.block(4) == nil)
        shell.run("counter", "0%\r20%\r100%\r\n")
        precondition(shell.block(5)?.output == "100%\n")
    }

    private static func reflow() {
        let shell = Shell(cols: 38, rows: 12), t = shell.terminal
        let command = "echo " + String(repeating: "x", count: 52)
        let output = String(repeating: "y", count: 71)
        shell.run(command, output + "\r\n")
        shell.run("false", "", status: 1)
        let expected = TerminalBlock(command: command, output: output + "\n", canInsert: true, commandTruncated: false, outputTruncated: false)
        precondition(shell.block(1) == expected)
        for width in [18, 38] {
            t.resize(cols: width, rows: 12)
            shell.marks.resized(in: t)
            precondition(shell.block(1) == expected)
        }
        t.softReset()
        precondition(shell.block(1) == expected)
        shell.start("stream")
        t.feed(text: String(repeating: "data\r\n", count: 30))
        t.buffer.yDisp = 1
        shell.marks.finish(0, in: t)
        precondition(shell.block(3)?.output == String(repeating: "data\n", count: 30))
    }

    private static func limits() {
        let shell = Shell(cols: 512)
        let long = String(repeating: "x", count: TerminalBlock.commandLimit - 1) + "文"
        shell.run(long, "ok\r\n")
        let input = shell.block(1)!
        precondition(!input.canInsert && input.commandTruncated && !input.outputTruncated && input.command.utf8.count == TerminalBlock.commandLimit - 1)
        precondition(input.output == "ok\n")
        let huge = String(repeating: "y", count: TerminalBlock.outputLimit - 1) + "字"
        shell.run("logs", huge)
        let output = shell.block(2)!
        precondition(output.canInsert && output.outputTruncated && !output.commandTruncated && output.output.utf8.count == TerminalBlock.outputLimit - 1)
    }

    private static func stale() {
        let shell = Shell(rows: 4, scrollback: 5), t = shell.terminal
        shell.run("first", "first output\r\n")
        t.feed(text: "\u{1b}[?1049h")
        precondition(shell.block(1) == nil)
        t.feed(text: "\u{1b}[?1049l")
        precondition(shell.block(1)?.command == "first")
        t.feed(text: "\u{1b}[H\u{1b}[2J")
        precondition(shell.block(1) == nil)
        for _ in 1...15 { shell.run("list", "content\r\n") }
        precondition(shell.block(2) == nil && shell.block(16)?.output == "content\n")
        shell.marks.clear()
        precondition(shell.block(16) == nil)
    }
}
