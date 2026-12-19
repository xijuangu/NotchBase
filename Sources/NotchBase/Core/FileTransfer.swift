import AppKit

enum FileTransfer {
    /// 保留顺序和符号链接。只接受本机文件 URL，不访问网络资源或解析普通文本。
    static func localURLs(_ urls: [URL]) -> [URL] {
        var paths: Set<String> = []
        return urls.compactMap { url in
            guard url.isFileURL, url.host == nil || url.host == "" || url.host == "localhost",
                  url.path.hasPrefix("/") else { return nil }
            let file = url.standardizedFileURL
            guard paths.insert(file.path).inserted else { return nil }
            return file
        }
    }

    @MainActor
    static func read(_ pasteboard: NSPasteboard) -> [URL] {
        guard pasteboard.types?.contains(.fileURL) == true else { return [] }
        let values = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
        return localURLs(values as? [URL] ?? [])
    }

    /// 可见页优先，其余按用户排序。一次投放只交给提示里明确展示的那个模块。
    @MainActor
    static func receiver(in registry: ModuleRegistry, layout: PageLayout) -> (any FileDropReceiving)? {
        preferred(in: registry, layout: layout) { $0 is any FileDropReceiving } as? any FileDropReceiving
    }

    @MainActor
    static func textReceiver(in registry: ModuleRegistry, layout: PageLayout) -> (any TextDropReceiving)? {
        preferred(in: registry, layout: layout) { $0 is any TextDropReceiving } as? any TextDropReceiving
    }

    @MainActor
    private static func preferred(in registry: ModuleRegistry, layout: PageLayout,
                                  matches: (any NotchModule) -> Bool) -> (any NotchModule)? {
        var first: (any NotchModule)?
        for module in registry.enabledModules where matches(module) {
            if layout.pageIndex(forModuleID: module.id) == layout.currentPage { return module }
            if first == nil { first = module }
        }
        return first
    }
}

/// 只按声明的类型预选。文件也可能提供路径字符串，绝不降级转交文本模块。
enum DropKind {
    case files, text
    static let maxTextBytes = 64 * 1024

    init?(types: [NSPasteboard.PasteboardType]?) {
        guard let types else { return nil }
        if types.contains(.fileURL) { self = .files }
        else if types.contains(.string) { self = .text }
        else { return nil }
    }

    @MainActor
    func deliver(from board: NSPasteboard, to module: any NotchModule) -> Bool {
        guard DropKind(types: board.types) == self else { return false }
        switch self {
        case .files:
            guard let receiver = module as? any FileDropReceiving else { return false }
            let files = FileTransfer.read(board)
            return !files.isEmpty && receiver.receiveFiles(files)
        case .text:
            // 只接收单个纯文本条目，不拼接、记录、监控或持久化内容。
            guard let receiver = module as? any TextDropReceiving,
                  let items = board.pasteboardItems, items.count == 1,
                  let value = items[0].string(forType: .string),
                  value.utf8.count <= Self.maxTextBytes,
                  !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
            return receiver.receiveText(value)
        }
    }
}
