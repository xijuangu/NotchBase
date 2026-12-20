import Foundation
@preconcurrency import SwiftTerm

/// 每个会话各自维护，不读取命令文本。仅弱引用 SwiftTerm 仍在缓冲区里的提示符行。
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
    }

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
        anchors.append(Anchor(line: line, entry: entry, column: origin.col, width: line.count,
                              generation: line.generation, trimmed: terminal.buffer.totalLinesTrimmed))
    }

    func finish(_ code: Int32) {
        defer { runningID = nil }
        guard let runningID, anchors.last?.entry.id == runningID else { return }
        anchors[anchors.count - 1].entry.status = code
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
        guard !terminal.isCurrentBufferAlternate else { return [] }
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

    private func reconcile(in terminal: Terminal) {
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

        anchors = anchors.compactMap { anchor in
            guard let line = anchor.line else { return nil }
            let hint = anchor.entry.row + anchor.trimmed - trimmed
            guard hint >= 0, let row = locate(line, hint: hint) else { return nil }

            // SwiftTerm 可复用 BufferLine。相同宽度下被覆盖的行不能靠对象身份重新认领。
            // 字号调整时 SwiftTerm 的 softReset 会抹掉屏幕标记，但保留提示符的单元格角色。
            if anchor.generation != line.generation {
                let position = Position(col: anchor.column, row: row)
                guard terminal.semanticContent(at: position) == .prompt(.initial),
                      anchor.width != line.count || terminal.semanticPromptMarks(at: row).isEmpty
                else { return nil }
            }
            var updated = anchor
            updated.entry.row = row
            updated.trimmed = trimmed
            updated.generation = line.generation
            updated.width = line.count
            return updated
        }
        if let selectedID, !anchors.contains(where: { $0.entry.id == selectedID }) { resume() }
    }
}
