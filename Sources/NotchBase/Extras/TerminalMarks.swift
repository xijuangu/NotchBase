import Foundation
@preconcurrency import SwiftTerm

/// 每个会话各自维护，不读取命令文本。仅弱引用 SwiftTerm 仍在缓冲区里的边界行。
@MainActor
final class TerminalMarks {
    struct Entry: Identifiable, Equatable {
        let id: Int
        let startedAt: Date
        let directory: String
        fileprivate(set) var row: Int
        fileprivate(set) var status: Int32?
        var failed: Bool { status.map { $0 != 0 } ?? false }
    }

    enum Destination: Equatable {
        case previous, next, previousFailure, nextFailure, lastFailure
        case entry(Int)
    }

    private struct Anchor {
        weak var line: BufferLine?
        var entry: Entry
        let column: Int
        var width: Int
        var generation: UInt64
        var trimmed: Int
        weak var output: BufferLine?
        weak var end: BufferLine?
        var endColumn = 0
    }

    private weak var source: Terminal?
    private var anchors: [Anchor] = []
    private var nextID = 1
    private var runningID: Int?
    private(set) var selectedID: Int?

    /// 仅在 zsh 确认命令开始后记录。OSC 133 的主提示符起点可跨越续行、软换行和滚动。
    func start(in terminal: Terminal, directory: String) {
        resume()
        runningID = nil
        guard !terminal.isCurrentBufferAlternate,
              let origin = terminal.activeSemanticPromptOrigin,
              terminal.semanticContent(at: origin) == .prompt(.initial),
              let line = terminal.bufferLine(atRow: origin.row) else { return }
        anchors.removeAll { $0.line == nil || $0.line === line }
        if anchors.count >= 128 { anchors.removeFirst() }
        let entry = Entry(id: nextID, startedAt: Date(), directory: directory, row: origin.row)
        nextID += 1
        runningID = entry.id
        source = terminal
        let cursor = Self.cursor(in: terminal)
        anchors.append(Anchor(line: line, entry: entry, column: origin.col, width: line.count,
                              generation: line.generation, trimmed: terminal.buffer.totalLinesTrimmed,
                              output: cursor.column == 0 ? cursor.line : nil))
    }

    func finish(_ code: Int32, in terminal: Terminal? = nil) {
        defer { runningID = nil }
        guard let runningID, anchors.last?.entry.id == runningID else { return }
        let index = anchors.count - 1
        anchors[index].entry.status = code
        guard let terminal = terminal ?? source, !terminal.isCurrentBufferAlternate else { return }
        let cursor = Self.cursor(in: terminal)
        anchors[index].end = cursor.line
        anchors[index].endColumn = cursor.column
    }

    // 光标相对于最新一屏。用户上滚时不能用当前视口的首行作为光标基准。
    static func cursor(in terminal: Terminal) -> (line: BufferLine?, column: Int) {
        var count = terminal.getTopVisibleRow() + terminal.rows
        if terminal.bufferLine(atRow: count) != nil {
            var upper = max(1, count * 2)
            while terminal.bufferLine(atRow: upper) != nil { upper *= 2 }
            while count < upper {
                let mid = (count + upper) / 2
                if terminal.bufferLine(atRow: mid) == nil { upper = mid } else { count = mid + 1 }
            }
        }
        let cursor = terminal.getCursorLocation()
        return (terminal.bufferLine(atRow: count - terminal.rows + cursor.y), cursor.x)
    }

    /// 到真正读取命令块时才解析行号。重排、回滚或清屏导致边界失效时，宁可放弃读取。
    func blockBounds(id: Int, in terminal: Terminal) -> (input: Position, output: Int, end: Position, finished: Bool)? {
        guard let index = reconcile(in: terminal, id: id) else { return nil }
        let anchor = anchors[index]
        let finished = anchor.entry.status != nil
        let (last, column) = finished ? (anchor.end, anchor.endColumn) : Self.cursor(in: terminal)
        guard let last, let first = anchor.output, finished || runningID == id else { return nil }
        let start = Position(col: anchor.column, row: anchor.entry.row)
        let next = index + 1 < anchors.count ? anchors[index + 1] : nil
        let limit = next?.entry.row ?? Int.max
        var row = start.row + 1
        var output: Int?
        while row <= limit, let line = terminal.bufferLine(atRow: row) {
            if line === first { output = row }
            if line === last {
                guard let output, column <= line.count, row < limit || column <= (next?.column ?? 0) else { return nil }
                return (start, output, Position(col: column, row: row), finished)
            }
            row += 1
        }
        return nil
    }

    func resume() { selectedID = nil }

    func clear() {
        resume()
        runningID = nil
        anchors.removeAll()
        // 不重用编号，避免仍然打开的菜单误跳至新命令。
    }

    func resized(in terminal: Terminal) {
        if !terminal.isCurrentBufferAlternate { reconcile(in: terminal) }
    }

    /// 返回最新在前的快照。替代屏幕不会改变正常屏幕的历史。
    func entries(in terminal: Terminal) -> [Entry] {
        guard terminal === source, !terminal.isCurrentBufferAlternate else { return [] }
        reconcile(in: terminal)
        return anchors.reversed().map(\.entry)
    }

    @discardableResult
    func jump(_ destination: Destination, in view: TerminalView) -> Entry? {
        guard let entry = select(destination, in: view.terminal) else { return nil }
        view.scrollTo(row: entry.row)
        return entry
    }

    /// 末页的多个目标可能对应同一个滚动位置，连续跳转时以选中的命令为准。
    func select(_ destination: Destination, in terminal: Terminal) -> Entry? {
        let commands = entries(in: terminal)
        let chosen: Entry?
        switch destination {
        case .entry(let id):
            chosen = commands.first { $0.id == id }
        case .lastFailure:
            chosen = commands.first(where: \.failed)
        case .previous, .previousFailure, .next, .nextFailure:
            let previous = destination == .previous || destination == .previousFailure
            let failuresOnly = destination == .previousFailure || destination == .nextFailure
            let top = terminal.getTopVisibleRow()
            let atBottom = terminal.bufferLine(atRow: top + terminal.rows) == nil
            let reference = commands.first(where: { $0.id == selectedID })?.row ?? (atBottom ? Int.max : top)
            let matches: (Entry) -> Bool = {
                (!failuresOnly || $0.failed) && (previous ? $0.row < reference : $0.row > reference)
            }
            chosen = previous ? commands.first(where: matches) : commands.last(where: matches)
        }
        if let chosen { selectedID = chosen.id }
        return chosen
    }

    /// 视口滚动和 PTY 输出只需校验当前定位，无需制作整份历史快照。
    func entry(id: Int, in terminal: Terminal) -> Entry? {
        guard let index = reconcile(in: terminal, id: id) else { return nil }
        return anchors[index].entry
    }

    @discardableResult
    private func reconcile(in terminal: Terminal, id: Int? = nil) -> Int? {
        guard terminal === source, !terminal.isCurrentBufferAlternate else { return nil }
        let trimmed = terminal.buffer.totalLinesTrimmed
        var moved: [ObjectIdentifier: Int]?

        // 正常滚动以累计淘汰行数修正下标。只有实际发生重排或清理回滚区时才重建位置索引。
        func locate(_ line: BufferLine, hint: Int) -> Int? {
            if terminal.bufferLine(atRow: hint) === line { return hint }
            if moved == nil {
                var index = [ObjectIdentifier: Int]()
                var row = 0
                while let current = terminal.bufferLine(atRow: row) {
                    index[ObjectIdentifier(current)] = row
                    row += 1
                }
                moved = index
            }
            return moved?[ObjectIdentifier(line)]
        }

        func refresh(_ anchor: inout Anchor) -> Bool {
            guard let line = anchor.line else { return false }
            let hint = anchor.entry.row + anchor.trimmed - trimmed
            guard hint >= 0, let row = locate(line, hint: hint) else { return false }

            // SwiftTerm 可复用 BufferLine。相同宽度下被覆盖的行不能靠对象身份重新认领。
            // 字号调整时 SwiftTerm 的 softReset 会抹掉屏幕标记，但保留提示符的单元格角色。
            if anchor.generation != line.generation {
                let position = Position(col: anchor.column, row: row)
                guard terminal.semanticContent(at: position) == .prompt(.initial),
                      anchor.width != line.count || terminal.semanticPromptMarks(at: row).isEmpty
                else { return false }
                anchor.generation = line.generation
            }
            anchor.width = line.count
            anchor.entry.row = row
            anchor.trimmed = trimmed
            return true
        }

        // 命令块还需下一条提示符作为边界。只有目标或边界失效时才整理全部标记。
        if let id {
            guard let first = anchors.first?.entry.id, id >= first else { return nil }
            let hint = id - first
            let exact = hint < anchors.count && anchors[hint].entry.id == id
            guard let index = exact ? hint : anchors.lastIndex(where: { $0.entry.id == id }) else { return nil }
            if refresh(&anchors[index]), index + 1 == anchors.count || refresh(&anchors[index + 1]) { return index }
        }
        var kept = 0
        for index in anchors.indices where refresh(&anchors[index]) {
            if index != kept { anchors[kept] = anchors[index] }
            kept += 1
        }
        anchors.removeLast(anchors.count - kept)
        if let selectedID, !anchors.contains(where: { $0.entry.id == selectedID }) { resume() }
        guard let id else { return nil }
        return anchors.firstIndex { $0.entry.id == id }
    }
}
