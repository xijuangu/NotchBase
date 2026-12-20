import SwiftUI
@preconcurrency import SwiftTerm

extension TerminalSession {
    enum BlockPart { case command, output }

    func block(_ id: Int, includeOutput: Bool = true) -> TerminalBlock? {
        guard navigation.enabled else { return nil }
        return navigation.marks.block(id: id, in: view.terminal, includeOutput: includeOutput)
    }

    /// 复制前先核实标记仍在。空输出或失效目标不得清空用户的剪贴板。
    func copyBlock(_ id: Int, part: BlockPart, expected: String? = nil, to board: NSPasteboard = .general) -> String {
        guard let item = block(id, includeOutput: part == .output), !(part == .command ? item.commandTruncated : item.outputTruncated)
        else { return "内容不完整，请到终端选取" }
        let value = part == .command ? item.command : item.output
        if let expected, expected != value { return "内容已变化，请重新展开" }
        guard !value.isEmpty else { return "这条命令没有输出" }
        board.clearContents()
        guard board.setString(value, forType: .string) else { return "无法写入剪贴板" }
        return part == .command ? "已复制命令" : "已复制输出"
    }

    /// 只接受可验证的空提示符。光标移到行首、软换行和多行编辑都不能绕过检查。
    var hasEmptyPrompt: Bool {
        guard let terminal = view.terminal, canTrack, !isBusy, !terminal.isCurrentBufferAlternate,
              let origin = terminal.activeSemanticPromptOrigin, let line = terminal.bufferLine(atRow: origin.row),
              terminal.semanticContent(at: origin) == .prompt(.initial) else { return false }
        let cursor = TerminalMarks.cursor(in: terminal)
        guard cursor.line === line, cursor.column > origin.col, cursor.column <= line.count,
              line.getTrimmedLength() <= cursor.column,
              terminal.bufferLine(atRow: origin.row + 1)?.isWrapped != true else { return false }
        for col in origin.col..<cursor.column where line[col].semanticContent == .input { return false }
        return true
    }
}

extension TerminalModule {
    /// 只填入文本，不清空编辑行或执行。临时记录须再次取自原标记，收藏须仍在偏好中。
    func recallBlock(_ id: Int, in tab: TerminalSession) -> String? {
        guard let item = tab.block(id, includeOutput: false), item.canInsert else { return "命令已失效或无法安全填入" }
        return fill(item.command, in: tab)
    }

    func fill(_ command: String, in tab: TerminalSession) -> String? {
        guard selected === tab, deck == .blocks || deck == .quick, restoring == nil,
              options.commandMarks, options.commandTitles,
              TerminalCommands.allowed(command, excluding: options.excludedPrefixes) else { return "不支持填入这条命令" }
        guard tab.hasEmptyPrompt else { return "请先回到空的命令提示符" }
        let previous = deck
        show(nil)
        guard tab.view.insertAtPrompt(command) else {
            show(previous)
            return "终端正在使用中，请稍后再试"
        }
        tab.navigation.resume()
        return nil
    }
}

/// ⌘K、⌘Y、⌘B 共用一个临时列表。只有展开的那一项读取输出。
struct TerminalCommandPanel: View {
    typealias Row = TerminalCommands.Row
    typealias Scope = TerminalCommands.Scope
    @ObservedObject var model: TerminalModule
    let tab: TerminalSession
    @State private var index: TerminalCommands?
    @State private var query = ""
    @State private var scope = Scope.all
    @State private var matches: [Row] = []
    @State private var current = 0
    @State private var expanded: TerminalBlock?
    @State private var notice: String?
    @State private var pin: Row?
    private var palette: TerminalPalette { model.options.theme.palette }
    private var selected: Row? { matches.indices.contains(current) ? matches[current] : nil }
    private var browsing: Bool { scope != .all && scope != .stars }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(palette.tint)
                TerminalSearchField(query: Binding(get: { query }, set: { query = $0; reload() }),
                                    prompt: browsing ? "筛选命令或目录" : (scope == .stars ? "搜索收藏" : "搜索命令、标签、工作区或操作"), step: move,
                                    submit: { if let selected { activate(selected) } },
                                    cancel: { model.show(nil) })
                if !query.isEmpty {
                    Button { query = ""; reload() } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).accessibilityLabel("清空搜索")
                }
                if model.options.commandMarks {
                    Picker("筛选", selection: $scope) {
                        ForEach(index?.scopes(model.options) ?? [.all], id: \.self) {
                            Text($0.rawValue).tag($0)
                        }
                    }.labelsHidden().pickerStyle(.segmented).fixedSize().controlSize(.small)
                }
            }
            .font(.system(size: 13)).padding(.horizontal, 18).frame(height: 46)
            Divider()
            ScrollViewReader { scroll in
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(matches) { item in row(item).id(item.id) }
                    }.padding(9)
                }
                .overlay {
                    if matches.isEmpty {
                        Text(query.isEmpty ? (scope == .stars ? "在历史中选中一条命令，点星标收藏" : "这里还没有记录") : "没有匹配项")
                            .foregroundStyle(palette.muted).font(.callout)
                    }
                }
                .onChange(of: selected?.id) { if let selected { scroll.scrollTo(selected.id) } }
                .onChange(of: expanded != nil) {
                    if expanded != nil, let selected { scroll.scrollTo(selected.id, anchor: .top) }
                }
            }
            HStack(spacing: 10) {
                if let notice {
                    Text(notice).foregroundStyle(palette.tint)
                } else {
                    Text("↑ ↓  选择")
                    if let selected {
                        Text("↩  " + (browsing ? "展开或收起" : (selected.reusable ? "填入，不执行" : "打开")))
                    }
                }
                Spacer(minLength: 6)
                if scope == .project, let index {
                    Text(TerminalSession.abbreviate(index.root)).truncationMode(.middle)
                }
                Text("\(matches.count) 项").monospacedDigit()
            }
            .lineLimit(1).font(.system(size: 11, weight: .medium)).foregroundStyle(palette.muted)
            .padding(.horizontal, 17).frame(height: 31).background(palette.bar)
        }
        .background(palette.background)
        .onAppear {
            index = TerminalCommands(model: model, tab: tab)
            scope = model.deck == .blocks ? .history : .all
            reload()
        }
        .onChange(of: scope) {
            reload()
            if scope == .history, let focus = tab.navigation.focus,
               let location = matches.firstIndex(where: { $0.entry?.id == focus.id }) {
                current = location
                if matches[location].reusable { expand(focus.id) }
            }
        }
        .onChange(of: model.options.favorites) {
            if scope == .stars && model.options.favorites.isEmpty { scope = .all }
            if !browsing { reload() }
        }
        .alert(item: $pin) { row in
            Alert(title: Text("收藏这条命令？"), message: Text("命令将以明文保存在本机，请先确认没有私人信息。\n\n" + row.title),
                  primaryButton: .default(Text("收藏")) { save(row) }, secondaryButton: .cancel(Text("取消")))
        }
    }

    private func reload() {
        matches = index?.results(query, scope: scope, options: model.options) ?? []
        current = 0
        expanded = nil
        notice = nil
    }

    private func move(_ step: Int) {
        guard !matches.isEmpty else { return }
        current = (current + matches.count + step) % matches.count
        expanded = nil
        notice = nil
    }

    private func expand(_ id: Int) {
        expanded = tab.block(id)
        if expanded == nil { notice = "这条记录已失效，请返回终端查看" }
    }

    private func save(_ row: Row) {
        guard model.options.favorites.count < TerminalCommands.limit else { notice = "最多收藏 12 条命令"; return }
        guard let entry = row.entry, valid(row, entry.id), !model.options.favorites.contains(row.title) else { return }
        model.options.favorites.insert(row.title, at: 0)
    }

    private func valid(_ row: Row, _ id: Int) -> Bool {
        guard model.selected === tab, model.options.commandTitles, row.reusable,
              let live = tab.block(id, includeOutput: false), live.canInsert, live.command == row.title,
              TerminalCommands.allowed(live.command, excluding: model.options.excludedPrefixes) else {
            notice = "这条命令已失效"
            return false
        }
        return true
    }

    private func activate(_ row: Row) {
        guard model.selected === tab, model.restoring == nil, model.deck == .blocks || model.deck == .quick else { return }
        let collapse = selected?.id == row.id && expanded != nil
        current = matches.firstIndex { $0.id == row.id } ?? 0
        expanded = nil
        notice = nil
        switch row.id {
        case .command(let id):
            if browsing { if !collapse { expand(id) } }
            else if valid(row, id) { notice = model.fill(row.title, in: tab) }
        case .favorite:
            if model.options.favorites.contains(row.title) { notice = model.fill(row.title, in: tab) }
        case .history: query = ""; scope = .history
        case .tab(let id): if let other = model.tabs.first(where: { $0.id == id }) { model.select(other) }
        case .workspace(let id): model.show(.projects, project: id)
        case .projects: model.show(.projects)
        case .failure: model.navigate(.lastFailure)
        case .find: model.openFind()
        case .rename: model.show(nil); model.requestRename(tab)
        case .alert(let requested):
            model.show(nil)
            if tab.alertOnce != requested { tab.toggleAlert() }
        case .new: model.show(nil); model.newSession()
        case .columns, .rows: model.show(nil); model.divide(row.id == .columns ? .columns : .rows)
        case .folder: model.show(nil); model.choose()
        }
    }

    private func row(_ item: Row) -> some View {
        let active = selected?.id == item.id
        let failed = item.entry?.failed == true
        let color = failed ? palette.failure : palette.tint
        let pinned = item.reusable && model.options.favorites.contains(item.title)
        return VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button { activate(item) } label: {
                    HStack(spacing: 11) {
                        Image(systemName: item.icon).frame(width: 17).foregroundStyle(color)
                        Text(item.title).font(.system(size: 13, weight: .medium, design: item.entry != nil || pinned ? .monospaced : .default))
                            .truncationMode(.middle).layoutPriority(1)
                        Spacer(minLength: 4)
                        Text(item.detail).foregroundStyle(palette.muted).truncationMode(.middle)
                        if let entry = item.entry, browsing {
                            if let code = entry.status, code != 0 { Text("退出码 \(code)").foregroundStyle(color).fixedSize() }
                            if entry.status == nil { Text("运行中").foregroundStyle(color) }
                            Text(entry.startedAt, format: .dateTime.hour().minute().second()).foregroundStyle(palette.muted).monospacedDigit().fixedSize()
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .accessibilityAddTraits(active ? .isSelected : [])
                if item.reusable && (active || pinned) {
                    Button {
                        if pinned { model.options.favorites.removeAll { $0 == item.title } }
                        else { pin = item }
                    } label: {
                        Image(systemName: pinned ? "star.fill" : "star").frame(width: 24, height: 26).foregroundStyle(palette.tint)
                    }
                    .help(pinned ? "取消收藏" : "收藏到本机…").accessibilityLabel(pinned ? "取消收藏" : "收藏到本机")
                }
            }
            .buttonStyle(.plain).lineLimit(1).font(.system(size: 11)).padding(.horizontal, 11).frame(height: 38)
            if active, let expanded, let entry = item.entry {
                output(expanded, entry: entry, item: item)
            }
        }
        .background(active ? color.opacity(0.11) : .clear, in: RoundedRectangle(cornerRadius: 7))
        .privacySensitive()
    }

    private func output(_ block: TerminalBlock, entry: TerminalMarks.Entry, item: Row) -> some View {
        // 长日志优先在原终端滚动，限制 SwiftUI 一次要排版的文本。
        let preview = block.output.prefix(8192)
        let clipped = preview.endIndex != block.output.endIndex
        return VStack(alignment: .leading, spacing: 12) {
            Text(preview.isEmpty ? "没有输出" : String(preview.dropLast(preview.hasSuffix("\n") ? 1 : 0)))
                .font(.system(size: CGFloat(model.options.fontSize - 1), design: .monospaced))
                .lineSpacing(3).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            if clipped || block.outputTruncated { Text("只预览开头部分，点定位查看原文").foregroundStyle(palette.muted) }
            HStack(spacing: 16) {
                Button("定位") { model.navigate(.entry(entry.id)) }
                Button(clipped ? "复制全部输出" : "复制输出") { notice = tab.copyBlock(entry.id, part: .output, expected: block.output) }
                    .disabled(block.outputTruncated || block.output.isEmpty)
                if item.reusable {
                    Button("复制命令") { if valid(item, entry.id) { notice = tab.copyBlock(entry.id, part: .command) } }
                    Spacer()
                    Button("填回提示符") { if valid(item, entry.id) { notice = model.recallBlock(entry.id, in: tab) } }
                }
            }
            .font(.system(size: 12, weight: .medium)).foregroundStyle(palette.tint).buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14).background(palette.bar, in: RoundedRectangle(cornerRadius: 6)).padding(4)
    }
}
