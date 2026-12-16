import AppKit

/// 模块只收到用户实际放下的文件。返回 true 表示已经接收，底座负责展开并定位。
@MainActor
protocol FileDropReceiving: NotchModule {
    func receiveFiles(_ urls: [URL]) -> Bool
}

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
        let candidates = registry.enabledModules.compactMap { $0 as? any FileDropReceiving }
        return candidates.first { layout.pageIndex(forModuleID: $0.id) == layout.currentPage } ?? candidates.first
    }
}
