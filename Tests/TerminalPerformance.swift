import Foundation
import SwiftTerm

/// 仅测真实 SwiftTerm 缓冲及 NotchBase 命令导航，避免将无窗口耗时解读为渲染帧率。
@main @MainActor
enum TerminalPerformance {
    static func main() {
        let headless = HeadlessTerminal(options: .init(cols: 100, rows: 24, scrollback: 2500)) { _ in }
        let terminal = headless.terminal!, marks = TerminalMarks()
        let line = "\u{1b}[32mOK\u{1b}[0m SwiftTerm · 项目编译完成 123456789\r\n"
        let chunk = Array(String(repeating: line, count: 32).utf8)
        print("无窗口终端 · 预热 1 轮，取 5 轮中位数")
        measure("8,192 行中英文彩色日志") {
            for _ in 0..<256 { terminal.feed(buffer: chunk[...]) }
        }
        let top = terminal.getTopVisibleRow()
        precondition(top == 2500 && terminal.bufferLine(atRow: top + 24) == nil)
        precondition(terminal.bufferLine(atRow: top)?.translateToString(skipNullCellsFollowingWide: true,
                     characterProvider: terminal.getCharacter(for:)).contains("项目编译完成") == true)

        for i in 1...128 {
            terminal.feed(text: "\u{1b}]133;P;k=i\u{7}项目 ❯ \u{1b}]133;B\u{7}echo \(i)\r\n")
            marks.start(in: terminal, directory: "/project")
            terminal.feed(text: "\u{1b}]133;C\u{7}\(i)\r\n")
            marks.finish(i % 8 == 0 ? 1 : 0)
        }
        precondition(marks.entries(in: terminal).count == 128)
        let focus = marks.select(.entry(64), in: terminal)!
        func focused() -> TerminalMarks.Entry? {
            // 用 1.4 的 TerminalMarks.swift 编译本探针时，传 -D BASELINE 复现旧的刷新路径。
            #if BASELINE
            marks.entries(in: terminal).first { $0.id == focus.id }
            #else
            marks.entry(id: focus.id, in: terminal)
            #endif
        }
        measure("128 个标记 · 滚动时定位刷新 1,000 次") {
            for i in 0..<1000 {
                terminal.buffer.yDisp = top - i
                precondition(focused() == focus)
            }
        }
        measure("相邻失败命令往返 100 次") {
            for _ in 0..<100 {
                precondition(marks.select(.previousFailure, in: terminal)?.id == 56)
                precondition(marks.select(.nextFailure, in: terminal)?.id == 64)
            }
        }
        terminal.buffer.yDisp = top
        terminal.feed(buffer: chunk[...])
        precondition(focused()?.row == focus.row - 32)
        for _ in 0..<80 { terminal.feed(buffer: chunk[...]) }
        precondition(focused() == nil && marks.selectedID == nil && marks.entries(in: terminal).isEmpty)
    }

    private static func measure(_ label: String, _ body: () -> Void) {
        body()
        let clock = ProcessInfo.processInfo
        let samples = (0..<5).map { _ in
            let start = clock.systemUptime
            body()
            return clock.systemUptime - start
        }
        print(label, String(format: "%.3f ms", samples.sorted()[2] * 1_000))
    }
}
