import AppKit
@preconcurrency import SwiftTerm

/// 每个会话独享导航位置和文件检查。历史只索引现有缓冲行，命令文字在展开列表时临时读取。
@MainActor
final class TerminalNavigation: ObservableObject {
    typealias Entry = TerminalMarks.Entry
    weak var session: TerminalSession?
    let marks = TerminalMarks()
    var enabled = true {
        didSet { if !enabled { clearFocus(); marks.clear() } }
    }
    @Published private(set) var focus: Entry?
    @Published private(set) var highlight: CGRect?
    @Published private(set) var location: TerminalLocation?
    var file: URL? { location?.url }
    @Published private(set) var notice: String?
    @Published private(set) var isTarget = false
    private var lookup: Task<Void, Never>?
    private var dismissal: Task<Void, Never>?
    private var editorRequest: Task<Void, Never>?
    private var refreshing = false

    var isPresenting: Bool { focus != nil || file != nil || notice != nil }
    var entries: [Entry] {
        guard let view = session?.view else { return [] }
        return marks.entries(in: view.terminal)
    }

    func start(directory: String) {
        guard let session else { return }
        if isTarget { target(false) }
        guard enabled else { return }
        marks.start(in: session.view.terminal, directory: directory)
    }

    func finish(_ code: Int32) {
        marks.finish(code, in: session?.view.terminal)
        refreshPosition()
    }

    func target(_ value: Bool) {
        if isTarget != value { isTarget = value }
    }

    func jump(_ destination: TerminalMarks.Destination) {
        guard let session, session.isSelected else { return }
        let view = session.view
        dismissFile()
        guard !view.terminal.isCurrentBufferAlternate else {
            message("退出全屏程序后可定位命令")
            return
        }
        guard let entry = marks.jump(destination, in: view) else {
            switch destination {
            case .next: resume()
            case .lastFailure: message("当前回滚记录中没有失败命令")
            case .previousFailure: message("没有更早的失败命令")
            case .nextFailure: message("没有更晚的失败命令")
            case .previous: message(focus == nil ? "暂无可定位的命令" : "已到最早的命令")
            case .entry: message("这条命令已滚出缓冲区")
            }
            return
        }
        focus = entry
        display(entry)
        view.window?.makeFirstResponder(view)
    }

    private func display(_ entry: Entry) {
        guard let view = session?.view else { return }
        let row = entry.row - view.terminal.getTopVisibleRow()
        let rect = (0..<view.terminal.rows).contains(row) && !view.terminal.isCurrentBufferAlternate
            ? CGRect(x: 0, y: CGFloat(row) * view.cell.height, width: view.bounds.width, height: view.cell.height)
            : nil
        if highlight != rect { highlight = rect }
    }

    /// 滚动、布局和输出都可能在解析字节或 SwiftUI 更新中触发，合并到下一轮刷新。
    func refreshPosition() {
        guard !refreshing, focus != nil else { return }
        refreshing = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            refreshing = false
            guard let focus else { return }
            guard let entry = entries.first(where: { $0.id == focus.id }) else {
                clearFocus()
                return
            }
            if focus != entry { self.focus = entry }
            display(entry)
        }
    }

    func resume() {
        dismissFile()
        clearFocus()
        session?.view.scroll(toPosition: 1)
    }

    func didType() {
        if isPresenting { dismissFile(); clearFocus() }
    }

    private func clearFocus() {
        marks.resume()
        if focus != nil { focus = nil }
        if highlight != nil { highlight = nil }
    }

    func clear() {
        dismissFile()
        target(false)
        clearFocus()
        marks.clear()
    }

    func dismissFile() {
        editorRequest?.cancel()
        editorRequest = nil
        lookup?.cancel()
        lookup = nil
        dismissal?.cancel()
        dismissal = nil
        if notice != nil { notice = nil }
        if location != nil { location = nil }
    }

    func message(_ text: String) {
        dismissFile()
        notice = text
        dismissal = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            self?.notice = nil
        }
    }

    func openEditor(_ editor: TerminalEditor,
                    launch: @escaping @MainActor (TerminalEditor, TerminalLocation) async throws -> Void = {
                        try await $0.open($1)
                    }) {
        guard let location, !location.url.hasDirectoryPath, editorRequest == nil,
              session?.view.wantsFocus?() == true else { return }
        editorRequest = Task { @MainActor [weak self] in
            guard !Task.isCancelled else { return }
            do {
                try await launch(editor, location)
                if !Task.isCancelled { self?.editorRequest = nil }
            } catch {
                guard !Task.isCancelled else { return }
                self?.editorRequest = nil
                self?.message(error.localizedDescription)
            }
        }
    }

    func inspect(at point: NSPoint) {
        guard let hit = session?.view.textAtPoint(point) else {
            message("这里没有可识别的路径")
            return
        }
        resolve(hit.line, at: hit.offset, row: hit.row)
    }

    func inspectSelection() {
        guard let view = session?.view, let text = view.getSelection(), !text.isEmpty else {
            message("请先选中路径，或按住 ⌘ 点按路径")
            return
        }
        resolve(text, at: nil, row: min(view.selection.start.row, view.selection.end.row))
    }

    /// 只在用户主动点按后读取文件元数据。检查旧输出时使用该条命令启动时的目录。
    func resolve(_ text: String, at index: Int?, row: Int?) {
        guard let session, let window = session.view.window, session.isSelected else { return }
        let base: String
        if let row, !session.isBusy, let prompt = session.view.terminal.activeSemanticPromptOrigin, row >= prompt.row {
            // 刚执行 cd 后，下一行未提交的输入已属于新目录。
            base = session.directory
        } else {
            base = row.flatMap { line in entries.first { $0.row <= line }?.directory } ?? session.directory
        }
        dismissFile()
        guard text.utf8.count <= (index == nil ? TerminalPaths.maxPathBytes : TerminalPaths.maxLineBytes) else { message("所选路径过长"); return }
        notice = "正在检查路径…"
        lookup = Task { @MainActor [weak self, weak session, weak window] in
            let candidate = await Task.detached(priority: .userInitiated) {
                if let index { return TerminalPaths.locate(line: text, at: index, directory: base) }
                return TerminalPaths.locate(selection: text, directory: base)
            }.value
            guard !Task.isCancelled, let self else { return }
            self.lookup = nil
            guard let session, let window, session.isSelected, session.view.window === window,
                  session.view.wantsFocus?() == true else { self.dismissFile(); return }
            guard let candidate else { self.message("未找到对应的本地文件或文件夹"); return }
            self.notice = nil
            self.location = candidate
        }
    }

    /// 只提取标注为输入的首行，屏幕上的命令输出和密码提示都不作为标题。
    func title(for entry: Entry) -> String {
        guard let terminal = session?.view.terminal, let line = terminal.bufferLine(atRow: entry.row) else { return "" }
        var title = ""
        for index in 0..<min(line.count, 512) {
            let cell = line[index]
            guard cell.semanticContent == .input else {
                if !title.isEmpty { break }
                continue
            }
            let ch = terminal.getCharacter(for: cell)
            if ch != "\0" && !ch.isNewline { title.append(ch) }
            if title.utf8.count >= 256 { break }
        }
        return title.trimmingCharacters(in: .whitespaces)
    }
}

extension TerminalSurface {
    var cell: CGSize {
        guard let size = cellSizeInPixels(source: terminal) else { return .init(width: 1, height: 1) }
        let scale = window?.backingScaleFactor ?? 1
        return .init(width: max(1, CGFloat(size.width) / scale), height: max(1, CGFloat(size.height) / scale))
    }

    /// 终端以字符格计数，解析器使用 Character 偏移。宽字符的第二格仍属于同一字符。
    func textAtPoint(_ point: NSPoint) -> (line: String, offset: Int, row: Int)? {
        guard bounds.contains(point), !terminal.isCurrentBufferAlternate else { return nil }
        let viewportRow = Int((bounds.height - point.y) / cell.height)
        let hitRow = viewportRow + terminal.getTopVisibleRow()
        let column = Int(point.x / cell.width)
        guard viewportRow < terminal.rows, let hit = terminal.bufferLine(atRow: hitRow),
              column < hit.getTrimmedLength() else { return nil }
        var start = hitRow
        while start > 0, hitRow - start < 32, terminal.bufferLine(atRow: start)?.isWrapped == true {
            start -= 1
        }
        if terminal.bufferLine(atRow: start)?.isWrapped == true { return nil }
        var text = ""
        var offset: Int?
        for row in start...start + 64 {
            guard let line = terminal.bufferLine(atRow: row) else { break }
            let length = line.getTrimmedLength()
            if row == hitRow {
                let index = column > 0 && line.getWidth(index: column - 1) == 2 ? column - 1 : column
                offset = text.count + line.translateToString(endCol: index, skipNullCellsFollowingWide: true,
                                                             characterProvider: terminal.getCharacter(for:)).count
            }
            text += line.translateToString(endCol: length, skipNullCellsFollowingWide: true,
                                           characterProvider: terminal.getCharacter(for:))
                .replacingOccurrences(of: "\0", with: " ")
            guard text.utf8.count <= TerminalPaths.maxLineBytes else { return nil }
            guard terminal.bufferLine(atRow: row + 1)?.isWrapped == true else {
                guard let offset, offset < text.count else { return nil }
                return (text, offset, hitRow)
            }
            if row == start + 64 { return nil }
        }
        return nil
    }
}
