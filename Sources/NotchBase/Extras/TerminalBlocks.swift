import Foundation
@preconcurrency import SwiftTerm

/// 用户明确选择命令块后才从现有屏幕缓冲提取快照。内容不写入标记或偏好。
struct TerminalBlock: Equatable {
    static let commandLimit = 16 * 1024
    static let outputLimit = 256 * 1024

    let command: String
    let output: String
    let canInsert: Bool
    let commandTruncated: Bool
    let outputTruncated: Bool

    static func allowsInsertion(_ command: String) -> Bool {
        !command.isEmpty && command.utf8.count <= commandLimit &&
            command.rangeOfCharacter(from: CharacterSet.controlCharacters.union(.newlines)) == nil
    }
}

extension TerminalMarks {
    func block(id: Int, in terminal: Terminal, includeOutput: Bool = true) -> TerminalBlock? {
        guard let bounds = blockBounds(id: id, in: terminal) else { return nil }
        var command = BlockText(limit: TerminalBlock.commandLimit)
        var output = BlockText(limit: TerminalBlock.outputLimit)

        // 保留用户输入的硬换行，拼接屏幕折行。续行提示符和主提示符都不属于输入。
        for row in bounds.input.row..<bounds.output {
            guard let line = terminal.bufferLine(atRow: row) else { return nil }
            if row > bounds.input.row && !line.isWrapped { command.append("\n") }
            let length = line.getTrimmedLength()
            var start = row == bounds.input.row ? bounds.input.col : 0
            while start < length, case .prompt(let kind) = line[start].semanticContent {
                if kind == .initial && !command.text.isEmpty { return nil }
                start += 1
            }
            guard start <= length else { return nil }
            // 屏幕覆盖或重绘后无法确认命令完整性时，不把其他单元格拼进可再次输入的命令。
            for column in start..<length where line[column].semanticContent != .input { return nil }
            command.append(line, from: start, to: length, in: terminal)
            if command.truncated { break }
        }
        guard !command.text.isEmpty else { return nil }

        let canInsert = bounds.finished && !command.truncated && TerminalBlock.allowsInsertion(command.text)
        if !includeOutput {
            return TerminalBlock(command: command.text, output: "", canInsert: canInsert,
                                 commandTruncated: command.truncated, outputTruncated: true)
        }

        // zsh 在没有尾换行的输出后画出一个反色 %。它和后面的填充格属于提示符。
        for row in bounds.output...bounds.end.row {
            guard let line = terminal.bufferLine(atRow: row) else { return nil }
            let length = min(line.getTrimmedLength(), row == bounds.end.row ? bounds.end.col : line.count)
            let stop = (0..<length).first { column in
                switch line[column].semanticContent {
                case .prompt, .input: return true
                case .none, .output: return false
                }
            }
            output.append(line, from: 0, to: stop ?? length, in: terminal)
            if stop != nil || output.truncated { break }
            // 刚好占满一行时，% 会在下一行被抹掉，原行仅保留零宽的行尾标记。
            if row + 1 == bounds.end.row, terminal.semanticPromptMarks(at: row).contains(where: { $0.kind == .right }) {
                break
            }
            if row < bounds.end.row && terminal.bufferLine(atRow: row + 1)?.isWrapped != true {
                output.append("\n")
            }
        }

        return TerminalBlock(command: command.text, output: output.text, canInsert: canInsert,
                             commandTruncated: command.truncated, outputTruncated: output.truncated)
    }
}

/// 在 UTF-8 字节上限内保留完整字符。终端制表符留下的空格和宽字符的占位格要区别处理。
private struct BlockText {
    let limit: Int
    var text = ""
    var truncated = false

    mutating func append(_ line: BufferLine, from start: Int, to end: Int, in terminal: Terminal) {
        let value = line.translateToString(startCol: start, endCol: end, skipNullCellsFollowingWide: true,
                                           characterProvider: terminal.getCharacter(for:))
        append(value.replacingOccurrences(of: "\0", with: " "))
    }

    mutating func append(_ value: String) {
        if text.utf8.count + value.utf8.count <= limit {
            text += value
        } else {
            truncated = true
            for character in value {
                guard text.utf8.count + character.utf8.count <= limit else { break }
                text.append(character)
            }
        }
    }
}
