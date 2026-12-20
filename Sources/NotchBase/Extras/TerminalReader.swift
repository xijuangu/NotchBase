import SwiftUI
@preconcurrency import SwiftTerm

extension TerminalSession {
    enum BlockPart { case command, output }

    func block(_ id: Int) -> TerminalBlock? {
        guard navigation.enabled else { return nil }
        return navigation.marks.block(id: id, in: view.terminal)
    }

    /// 复制前先核实标记仍在。空输出或失效目标不得清空用户的剪贴板。
    func copyBlock(_ id: Int, part: BlockPart, to board: NSPasteboard = .general) -> String {
        guard let item = block(id), !(part == .command ? item.commandTruncated : item.outputTruncated)
        else { return "内容不完整，请到终端选取" }
        let value = part == .command ? item.command : item.output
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
    /// 只填入文本。任何失败都保留已有编辑行，不发送清行或执行按键。
    func recallBlock(_ id: Int, in tab: TerminalSession) -> String? {
        guard selected === tab, deck == .blocks, restoring == nil, let item = tab.block(id) else {
            return "命令已失效"
        }
        guard item.canInsert else { return "仅可填入完整、已结束的单行命令" }
        guard tab.hasEmptyPrompt else { return "请先回到空的命令提示符" }
        show(nil)
        guard tab.view.insertAtPrompt(item.command) else {
            show(.blocks)
            return "终端正在使用中，请稍后再试"
        }
        tab.navigation.resume()
        return nil
    }
}

/// 同一时刻只解开一个块。阅读期间不修改终端的行列数，也不依赖复制整个回滚区。
struct TerminalBlockReader: View {
    @ObservedObject var model: TerminalModule
    let tab: TerminalSession
    @State private var expanded: Int?
    @State private var query = ""
    @State private var failedOnly = false
    @State private var notice: String?
    @State private var dismissal: Task<Void, Never>?
    private var palette: TerminalPalette { model.options.theme.palette }

    var body: some View {
        let entries = tab.navigation.entries
        let visible = entries.filter { item in
            (!failedOnly || item.failed) && (query.isEmpty || title(item).localizedCaseInsensitiveContains(query)
                || item.directory.localizedCaseInsensitiveContains(query))
        }
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(palette.muted)
                TextField(model.options.commandTitles ? "筛选命令或目录" : "筛选编号或目录", text: $query)
                    .textFieldStyle(.plain).font(.system(size: 12))
                if !query.isEmpty {
                    Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .accessibilityLabel("清空筛选")
                }
                Text("\(visible.count) 条").foregroundStyle(palette.muted).monospacedDigit()
                Button { failedOnly.toggle() } label: {
                    Label("只看失败", systemImage: failedOnly ? "checkmark.circle.fill" : "exclamationmark.circle")
                        .padding(.horizontal, 9).frame(height: 24)
                        .foregroundStyle(failedOnly ? palette.failure : palette.muted)
                        .background((failedOnly ? palette.failure : palette.muted).opacity(0.1), in: Capsule())
                }
                Button { expanded = nil } label: {
                    Label("全部折叠", systemImage: "arrow.up.and.down.text.horizontal")
                }.disabled(expanded == nil)
            }
            .font(.system(size: 11, weight: .medium)).buttonStyle(.plain)
            .padding(.horizontal, 18).frame(height: 44)
            Divider()
            ScrollViewReader { scroll in
                ScrollView {
                    LazyVStack(spacing: 7) {
                        ForEach(visible) { entry in
                            row(entry).id(entry.id)
                        }
                    }
                    .padding(.horizontal, 14).padding(.vertical, 12)
                }
                .overlay {
                    if visible.isEmpty {
                        Text(entries.isEmpty ? "命令运行后，可以在这里查看输出" : "没有匹配的命令")
                            .font(.callout).foregroundStyle(palette.muted)
                    }
                }
                .onAppear {
                    if let id = tab.navigation.focus?.id {
                        expanded = id
                        scroll.scrollTo(id, anchor: .top)
                    }
                }
                .onChange(of: expanded) {
                    if let expanded { scroll.scrollTo(expanded, anchor: .top) }
                }
            }
            HStack {
                Image(systemName: notice == nil ? "terminal" : "info.circle")
                Text(notice ?? "点按命令展开输出 · 填回只写入空提示符")
                Spacer()
                Text("⌘B").monospaced()
            }
            .lineLimit(1).font(.system(size: 11, weight: .medium))
            .foregroundStyle(notice == nil ? palette.muted : palette.tint)
            .padding(.horizontal, 17).frame(height: 31).background(palette.bar)
        }
        .background(palette.background)
        .onDisappear { dismissal?.cancel() }
        .onExitCommand { model.show(nil) }
    }

    private func title(_ entry: TerminalMarks.Entry) -> String {
        let value = model.options.commandTitles ? tab.navigation.title(for: entry) : ""
        return value.isEmpty ? "命令 #\(entry.id)" : value
    }

    private func notify(_ text: String) {
        dismissal?.cancel()
        notice = text
        dismissal = Task { @MainActor in
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            notice = nil
        }
    }

    @ViewBuilder private func row(_ entry: TerminalMarks.Entry) -> some View {
        let open = expanded == entry.id
        let color = entry.failed ? palette.failure : palette.tint
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 9) {
                Button { expanded = open ? nil : entry.id } label: {
                    HStack(spacing: 10) {
                        Image(systemName: open ? "chevron.down" : "chevron.right")
                            .font(.system(size: 10, weight: .bold)).foregroundStyle(palette.muted).frame(width: 11)
                        Image(systemName: entry.failed ? "exclamationmark.circle" : (entry.status == nil ? "hourglass" : "checkmark"))
                            .foregroundStyle(color).frame(width: 14)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(title(entry)).font(.system(size: 12, weight: .medium, design: .monospaced))
                            HStack(spacing: 8) {
                                Text(entry.startedAt, format: .dateTime.hour().minute().second()).monospacedDigit().fixedSize()
                                Text(TerminalSession.abbreviate(entry.directory)).truncationMode(.middle)
                            }.foregroundStyle(palette.muted)
                        }.lineLimit(1).frame(maxWidth: .infinity, alignment: .leading).privacySensitive()
                        if let code = entry.status, code != 0 { Text("退出码 \(code)").fixedSize().foregroundStyle(color) }
                    }
                    .contentShape(Rectangle())
                }
                icon("scope", "定位到终端") { model.navigate(.entry(entry.id)) }
                icon("terminal", "复制命令") { notify(tab.copyBlock(entry.id, part: .command)) }
                icon("doc.on.doc", "只复制输出") { notify(tab.copyBlock(entry.id, part: .output)) }
                icon("arrow.turn.down.left", "填回提示符，不执行") {
                    if let message = model.recallBlock(entry.id, in: tab) { notify(message) }
                }.disabled(entry.status == nil)
            }
            .font(.system(size: 11)).buttonStyle(.plain)
            .padding(.horizontal, 11).frame(height: 50)
            .background(open ? color.opacity(0.08) : palette.muted.opacity(0.045))
            if open {
                Divider()
                if let block = tab.block(entry.id) {
                    VStack(alignment: .leading, spacing: 7) {
                        if model.options.commandTitles && title(entry) != block.command {
                            Text(block.command).foregroundStyle(color)
                        }
                        Text(block.output.isEmpty ? "暂无输出" : String(block.output.dropLast(block.output.hasSuffix("\n") ? 1 : 0)))
                            .foregroundStyle(block.output.isEmpty ? palette.muted : palette.text)
                        if block.commandTruncated { Text("命令过长，已禁用回填").foregroundStyle(palette.failure) }
                        if block.outputTruncated { Text("输出过长，仅显示部分内容").foregroundStyle(palette.failure) }
                    }
                    .textSelection(.enabled).privacySensitive().lineSpacing(3)
                    .font(.system(size: CGFloat(model.options.fontSize - 1), design: .monospaced))
                    .fixedSize(horizontal: false, vertical: true).padding(14)
                } else {
                    Text("这条命令的内容已不完整，请返回终端查看").foregroundStyle(palette.muted).padding(14)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.bar.opacity(0.65)).clipShape(RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(open ? color.opacity(0.34) : palette.muted.opacity(0.13)))
    }

    private func icon(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 12, weight: .medium))
                .frame(width: 21, height: 24).contentShape(Rectangle())
        }
        .foregroundStyle(palette.muted).help(label).accessibilityLabel(label)
    }
}
