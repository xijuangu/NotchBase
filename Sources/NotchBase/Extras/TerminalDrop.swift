import AppKit

/// 每个终端窗格独享一个接收器。悬停只看类型和位置，用户放手后再读取文件 URL。
@MainActor
final class TerminalDrop {
    static let maxCount = 32
    static let maxBytes = 16 * 1024

    private weak var target: NSView?
    private weak var window: NSWindow?
    private var sequence: Int?
    private var consumed: Int?
    private var preparedPoint: NSPoint?
    private var boardName: NSPasteboard.Name?
    private var changeCount: Int?

    func reset() {
        target = nil
        window = nil
        sequence = nil
        preparedPoint = nil
        boardName = nil
        changeCount = nil
    }

    func update(_ sender: NSDraggingInfo, in view: NSView) -> NSDragOperation {
        reset()
        guard sender.draggingSequenceNumber != consumed,
              accepts(sender, in: view, at: sender.draggingLocation) else { return [] }
        target = view
        window = view.window
        sequence = sender.draggingSequenceNumber
        return .copy
    }

    func prepare(_ sender: NSDraggingInfo, in view: NSView) -> Bool {
        let point = sender.draggingLocation
        guard sequence == sender.draggingSequenceNumber, view === target, view.window === window,
              accepts(sender, in: view, at: point) else { reset(); return false }
        preparedPoint = point
        boardName = sender.draggingPasteboard.name
        changeCount = sender.draggingPasteboard.changeCount
        return true
    }

    func perform(_ sender: NSDraggingInfo, in view: NSView, insert: (String) -> Bool) -> Bool {
        guard sequence == sender.draggingSequenceNumber, view === target, let window, view.window === window,
              let point = preparedPoint, let boardName, let changeCount else { return false }
        consumed = sequence
        reset()

        // AppKit 确认投放后鼠标可以继续移动。固定松手时的位置，窗格移走或被替换时拒收。
        let board = sender.draggingPasteboard
        guard board.name == boardName, board.changeCount == changeCount,
              accepts(sender, in: view, at: point),
              let paths = Self.read(board),
              board.changeCount == changeCount, view.window === window,
              accepts(sender, in: view, at: point) else { return false }
        return insert(paths)
    }

    private func accepts(_ sender: NSDraggingInfo, in view: NSView, at point: NSPoint) -> Bool {
        // macOS 的 visibleRect 可能超出未裁切子视图的 bounds，双窗格必须同时满足两者。
        guard let window = view.window, window === sender.draggingDestinationWindow,
              window.isVisible, !window.isMiniaturized, !window.ignoresMouseEvents, window.attachedSheet == nil,
              !view.isHiddenOrHasHiddenAncestor, view.bounds.intersection(view.visibleRect).contains(view.convert(point, from: nil)),
              sender.draggingSourceOperationMask.contains(.copy),
              sender.draggingPasteboard.types?.contains(.fileURL) == true else { return false }
        return true
    }

    private static func read(_ board: NSPasteboard) -> String? {
        guard let items = board.pasteboardItems, (1...maxCount).contains(items.count) else { return nil }
        var urls: [URL] = []
        for item in items {
            // 不接受仅提供文字路径的条目，也不跳过混合批次中的无效项。
            guard let raw = item.string(forType: .fileURL), raw.utf8.count <= 3 * maxBytes,
                  let url = URL(string: raw, encodingInvalidCharacters: false) else { return nil }
            urls.append(url)
        }
        return quotedPaths(urls)
    }

    /// 逐项引用整个绝对路径，单引号先结束引用、转义，再恢复引用。结果没有尾随换行。
    static func quotedPaths(_ urls: [URL]) -> String? {
        guard (1...maxCount).contains(urls.count) else { return nil }
        var seen: Set<String> = []
        var result = ""
        for url in urls {
            let encoded = url.path(percentEncoded: true).lowercased()
            guard url.isFileURL, ["", "localhost"].contains(url.host?.lowercased() ?? ""),
                  url.user == nil, url.password == nil, url.port == nil, url.query == nil, url.fragment == nil,
                  !encoded.contains("%2f"), !encoded.contains("%00") else { return nil }
            let path = url.path
            guard path.hasPrefix("/"), !path.hasPrefix("//"), path.utf8.count <= maxBytes,
                  path.rangeOfCharacter(from: CharacterSet.controlCharacters.union(.newlines)) == nil else { return nil }
            guard seen.insert(path).inserted else { continue }
            let file = URL(fileURLWithPath: path, isDirectory: false).resolvingSymlinksInPath()
            guard let values = try? file.resourceValues(forKeys: [.volumeIsLocalKey, .isRegularFileKey, .isDirectoryKey]),
                  values.volumeIsLocal == true, values.isRegularFile == true || values.isDirectory == true else { return nil }
            let quoted = "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
            if !result.isEmpty { result += " " }
            guard result.utf8.count + quoted.utf8.count <= maxBytes else { return nil }
            result += quoted
        }
        return result
    }
}
