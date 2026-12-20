import Foundation

/// 仅在面板打开时构建。保存命令编号和可见文本，查询、移动选中项时不再访问终端。
struct TerminalCommands {
    enum Scope: String { case all = "全部", history = "历史", project = "本项目", failed = "失败", stars = "收藏" }
    enum Target: Hashable {
        case command(Int), favorite(Int), tab(UUID), workspace(UUID)
        case projects, history, failure, find, new, rename, alert(Bool), columns, rows, folder
    }

    struct Row: Identifiable {
        let id: Target
        let icon: String
        let title: String
        let detail: String
        var entry: TerminalMarks.Entry?
        var reusable = false

        init(_ id: Target, _ icon: String, _ title: String, _ detail: String) {
            self.id = id
            self.icon = icon
            self.title = title
            self.detail = detail
        }
    }

    static let limit = 12
    private static let sensitive = try! NSRegularExpression(pattern: [
        #"token|secret|password|passwd|passphrase|api[-_]?key|private[-_]?key|authorization|bearer |cookie|credential"#,
        #"(?:^|\s)(?:\w+_key|pass|pwd)=|://[^/\s]+@|(?:curl|wget)\s.*?(?:-u |--user[ =])"#,
        #"(?:login|sshpass|mysql)\s.*?-p|(?:gh[pousr]|github_pat)_|sk-[a-z0-9_-]{12}"#
    ].joined(separator: "|"))

    // 仅是默认遮蔽规则。命令不会自动保存，收藏前仍需用户确认。
    static func allowed(_ line: String, excluding prefixes: String = "") -> Bool {
        guard line.utf8.count <= 1024, line.first?.isWhitespace == false, TerminalBlock.allowsInsertion(line) else { return false }
        let lower = line.lowercased()
        guard !prefixes.split(whereSeparator: { $0 == "," || $0 == "，" }).contains(where: {
            let prefix = $0.trimmingCharacters(in: .whitespaces).lowercased()
            return !prefix.isEmpty && lower.hasPrefix(prefix)
        }) else { return false }
        return sensitive.firstMatch(in: lower, range: NSRange(lower.startIndex..., in: lower)) == nil
    }

    let root: String
    private var history: [Row] = []
    private var actions: [Row] = []

    func scopes(_ options: TerminalModule.Options) -> [Scope] {
        var filters: [Scope] = [.all, .history]
        if history.contains(where: { !Self.under($0.entry?.directory ?? "", root) }) { filters.append(.project) }
        if history.contains(where: { $0.entry?.failed == true }) { filters.append(.failed) }
        if options.commandTitles && !options.favorites.isEmpty { filters.append(.stars) }
        return filters
    }

    static func under(_ path: String, _ root: String) -> Bool {
        path == root || path.hasPrefix(root == "/" ? root : root + "/")
    }

    @MainActor init(model: TerminalModule, tab: TerminalSession) {
        let folder = tab.folder.path
        root = folder != FileManager.default.homeDirectoryForCurrentUser.path && Self.under(tab.directory, folder)
            ? folder : tab.directory
        let options = model.options
        if options.commandMarks {
            for entry in tab.navigation.entries {
                let input = options.commandTitles ? tab.block(entry.id, includeOutput: false) : nil
                let visible = input.flatMap { value in
                    !value.commandTruncated && Self.allowed(value.command, excluding: options.excludedPrefixes) ? value.command : nil
                }
                var row = Row(.command(entry.id), entry.failed ? "exclamationmark.circle" : "terminal",
                              visible ?? "命令 #\(entry.id)", TerminalSession.abbreviate(entry.directory))
                row.entry = entry
                row.reusable = visible != nil && input?.canInsert == true
                history.append(row)
            }
        }
        for (index, peer) in model.tabs.enumerated() where peer !== tab {
            actions.append(Row(.tab(peer.id), "rectangle.on.rectangle", peer.displayName, "标签  ⌘\(index + 1)"))
        }
        for item in options.projects {
            actions.append(Row(.workspace(item.id), item.layoutIcon, item.name, "工作区 · 预览"))
        }
        actions.append(Row(.find, "text.magnifyingglass", "查找输出", "⌘F"))
        if options.commandMarks {
            actions.append(Row(.history, "clock.arrow.circlepath", "命令历史与输出", "⌘Y"))
            if history.contains(where: { $0.entry?.failed == true }) {
                actions.append(Row(.failure, "exclamationmark.circle", "定位最近失败", "⇧⌘J"))
            }
        }
        actions.append(Row(.projects, "square.stack.3d.up", "管理项目工作区", "⇧⌘P"))
        if model.canCreate { actions.append(Row(.new, "plus", "新建标签", "⌘T")) }
        if model.canCreate || model.activeSplit != nil {
            actions.append(Row(.columns, "rectangle.split.2x1", "左右分屏", "⌘D"))
            actions.append(Row(.rows, "rectangle.split.1x2", "上下分屏", "⇧⌘D"))
        }
        if tab.canTrack { actions.append(Row(.alert(!tab.alertOnce), "bell", tab.alertOnce ? "取消本次提醒" : "本次完成时提醒", "⌥⌘A")) }
        actions.append(Row(.rename, "pencil", "重命名标签", "⌘I"))
        actions.append(Row(.folder, "folder", "选择启动目录…", "新会话"))
    }

    func results(_ query: String, scope: Scope, options: TerminalModule.Options) -> [Row] {
        let needle = query.trimmingCharacters(in: .whitespaces).lowercased()
        var list: [Row] = []
        if options.commandMarks && options.commandTitles && (scope == .all || scope == .stars) {
            for (index, text) in options.favorites.enumerated() where Self.allowed(text, excluding: options.excludedPrefixes) {
                var pin = Row(.favorite(index), "terminal", text, "")
                pin.reusable = true
                list.append(pin)
            }
        }
        switch scope {
        case .stars: break
        case .all:
            var seen = Set(list.map(\.title))
            var recent = [Row]()
            for row in history where row.reusable {
                guard !needle.isEmpty || Self.under(row.entry?.directory ?? "", root),
                      seen.insert(row.title).inserted else { continue }
                recent.append(row)
                if needle.isEmpty && recent.count == 3 { break }
            }
            list += recent + actions
        case .history: list = history
        case .failed: list = history.filter { $0.entry?.failed == true }
        case .project: list = history.filter { Self.under($0.entry?.directory ?? "", root) }
        }
        guard !needle.isEmpty else { return list }
        guard needle.utf8.count <= 4096 else { return [] }
        // 完整匹配优先，其次前缀、包含、顺序简写和目录。相同分数保持收藏及最近优先。
        return list.compactMap { item -> (Row, Int)? in
            let title = item.title.lowercased()
            if title == needle { return (item, 0) }
            if title.hasPrefix(needle) { return (item, 1) }
            if title.contains(needle) { return (item, 2) }
            var chars = title.makeIterator()
            if needle.allSatisfy({ ch in
                while let next = chars.next() { if next == ch { return true } }
                return false
            }) { return (item, 3) }
            return item.detail.lowercased().contains(needle) ? (item, 4) : nil
        }.sorted { $0.1 < $1.1 }.map(\.0)
    }
}
