import SwiftUI

struct TerminalInteractionPreferences: View {
    @ObservedObject var model: TerminalModule

    var body: some View {
        PreferenceGroup("命令导航") {
            PreferenceRow { PreferenceToggle("在当前会话标记命令位置", isOn: $model.options.commandMarks) }
            Divider()
            PreferenceRow { PreferenceToggle("在列表中显示命令首行", isOn: $model.options.commandTitles) }
                .disabled(!model.options.commandMarks)
        }
        Text("⌘Y 打开列表，⌘B 查看命令块，⇧⌘J 定位最近失败。每个标签最多保留 128 个位置。关闭标记会清空索引，终端输出保留。")
            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        PreferenceGroup("文件与编辑器") {
            PreferenceRow {
                Text("打开方式")
                Spacer()
                Picker("打开方式", selection: $model.options.editor) {
                    ForEach(TerminalEditor.allCases) { editor in Text(editor.title).tag(editor) }
                }.labelsHidden().fixedSize()
            }
            Divider()
            PreferenceRow { PreferenceToggle("允许把文件和文件夹拖入提示符", isOn: $model.options.fileDrops) }
        }
        Text("⌘ 点按路径后按 ⇧⌘O 打开文件。VS Code 和 Cursor 支持行列，Xcode 定位到行。自动选择优先使用这三款中关联该文件的编辑器。拖入只插入路径。")
            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}

/// 仅在弹出列表时解析仍然存在的标记，关闭后不保留列表内容。
struct TerminalCommandList: View {
    @ObservedObject var model: TerminalModule
    let tab: TerminalSession
    @State private var failuresOnly = false
    private var palette: TerminalPalette { model.options.theme.palette }

    var body: some View {
        let entries = tab.navigation.entries
        let failures = entries.filter(\.failed)
        let shown = failuresOnly ? failures : entries
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "clock.arrow.circlepath").foregroundStyle(palette.tint)
                Text("命令导航").font(.system(size: 13, weight: .semibold))
                Spacer()
                filter("全部", count: entries.count, failed: false)
                filter("失败", count: failures.count, failed: true)
            }
            .padding(.horizontal, 14).frame(height: 44)
            separator
            if shown.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: failuresOnly ? "checkmark.circle" : "terminal")
                        .font(.system(size: 22)).foregroundStyle(palette.tint)
                    Text(failuresOnly ? "没有失败的命令" : "运行命令后可在这里定位")
                        .font(.system(size: 12, weight: .medium))
                }
                .frame(height: 95)
            } else {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(shown) { entry in
                            let text = model.options.commandTitles ? tab.navigation.title(for: entry) : ""
                            CommandRow(entry: entry, title: text, palette: palette,
                                       selected: entry.id == tab.navigation.focus?.id) {
                                model.navigate(.entry(entry.id))
                            }
                        }
                    }
                    .padding(6)
                }
                .frame(height: min(312, CGFloat(shown.count) * 50 + 10))
            }
            separator
            HStack {
                Button("最近失败   ⇧⌘J") { model.navigate(.lastFailure) }
                    .disabled(failures.isEmpty).opacity(failures.isEmpty ? 0.4 : 1)
                Spacer()
                Button("查看命令块   ⌘B") { model.show(.blocks) }.foregroundStyle(palette.tint)
            }
            .buttonStyle(.plain)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(palette.muted)
            .padding(.horizontal, 14).frame(height: 34)
        }
        .frame(width: 370)
        .foregroundStyle(palette.text)
        .background(palette.background)
        .onExitCommand { model.historyVisible = false }
    }

    private var separator: some View { Rectangle().fill(palette.muted.opacity(0.15)).frame(height: 1) }

    private func filter(_ title: String, count: Int, failed: Bool) -> some View {
        let active = failuresOnly == failed
        return Button { failuresOnly = failed } label: {
            Text("\(title)  \(count)").font(.system(size: 11, weight: .medium)).monospacedDigit()
                .foregroundStyle(active ? palette.text : palette.muted)
                .padding(.horizontal, 8).frame(height: 23)
                .background(palette.muted.opacity(active ? 0.18 : 0), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}

private struct CommandRow: View {
    let entry: TerminalMarks.Entry
    let title: String
    let palette: TerminalPalette
    let selected: Bool
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: entry.failed ? "exclamationmark.circle" : (entry.status == nil ? "hourglass" : "checkmark"))
                    .font(.system(size: 12, weight: .semibold)).frame(width: 16)
                    .foregroundStyle(entry.failed ? palette.failure : palette.tint)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title.isEmpty ? "命令 #\(entry.id)" : title)
                        .font(.system(size: 12, weight: .medium, design: .monospaced))
                    Text(TerminalSession.abbreviate(entry.directory))
                        .foregroundStyle(palette.muted).truncationMode(.middle)
                }.frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .trailing, spacing: 3) {
                    Text(entry.startedAt, format: .dateTime.hour().minute().second()).monospacedDigit()
                    Text(entry.status.map { $0 == 0 ? "完成" : "退出码 \($0)" } ?? "运行中")
                        .foregroundStyle(entry.failed ? palette.failure : palette.muted)
                }
                .foregroundStyle(palette.muted).fixedSize()
            }
            .lineLimit(1).font(.system(size: 11)).privacySensitive()
            .padding(.horizontal, 10).frame(height: 48)
            .background(selected ? (entry.failed ? palette.failure : palette.tint).opacity(0.11) : palette.text.opacity(hovered ? 0.07 : 0),
                        in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hovered = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct TerminalFeedback: View {
    @ObservedObject var navigation: TerminalNavigation
    let palette: TerminalPalette

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let rect = navigation.highlight {
                let color = navigation.focus?.failed == true ? palette.failure : palette.tint
                RoundedRectangle(cornerRadius: 3).fill(color.opacity(0.12))
                    .overlay(alignment: .leading) { Capsule().fill(color).frame(width: 3) }
                    .padding(.leading, -9)
                    .frame(maxWidth: .infinity).frame(height: rect.height)
                    .offset(y: rect.minY)
            }
            if navigation.isTarget {
                RoundedRectangle(cornerRadius: 9).fill(palette.tint.opacity(0.07))
                    .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(palette.tint.opacity(0.85), lineWidth: 1.5))
                    .padding(.horizontal, -6)
                    .overlay {
                        Label("松开插入路径", systemImage: "text.cursor")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(palette.tint).padding(.horizontal, 13).padding(.vertical, 8)
                            .background(palette.bar, in: Capsule())
                    }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .animateChange(.feedback, for: navigation.isTarget)
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}

struct TerminalInspectionBar: View {
    @ObservedObject var model: TerminalModule
    @ObservedObject var navigation: TerminalNavigation
    let palette: TerminalPalette
    let tab: TerminalSession

    var body: some View {
        HStack(spacing: 10) {
            if let url = navigation.file {
                Image(systemName: url.hasDirectoryPath ? "folder" : "doc").foregroundStyle(palette.tint)
                Text(TerminalSession.abbreviate(url.path)).truncationMode(.middle)
                    .privacySensitive().help(url.path)
                if let location = navigation.location, let line = location.line {
                    Text(location.column.map { "行 \(line) · 列 \($0)" } ?? "行 \(line)")
                        .monospacedDigit().fixedSize().foregroundStyle(palette.tint)
                }
                Spacer(minLength: 2)
                if !url.hasDirectoryPath {
                    let editor = model.options.editor
                    Button { navigation.openEditor(editor) } label: {
                        Label(editor == .automatic ? "编辑" : editor.title, systemImage: "chevron.left.forwardslash.chevron.right")
                            .font(.system(size: 11, weight: .medium)).fixedSize()
                            .padding(.horizontal, 8).frame(height: 22)
                            .foregroundStyle(palette.tint).background(palette.tint.opacity(0.11), in: RoundedRectangle(cornerRadius: 5))
                    }
                    .buttonStyle(.plain).help("在编辑器中打开 · ⇧⌘O")
                }
                tool("folder", "在访达中显示") {
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                }
                tool("doc.on.doc", "复制路径") {
                    NSPasteboard.general.clearContents()
                    let ok = NSPasteboard.general.setString(url.path, forType: .string)
                    navigation.message(ok ? "已复制完整路径" : "无法复制路径")
                }
                tool("text.cursor", "插入带引号的路径") {
                    guard let text = TerminalDrop.quotedPaths([url]), tab.view.insertAtPrompt(text) else {
                        navigation.message("请检查文件是否存在，并等到提示符出现")
                        return
                    }
                    navigation.dismissFile()
                }.disabled(!tab.view.acceptsPaths)
                tool("xmark", "关闭路径操作", navigation.dismissFile)
            } else if let notice = navigation.notice {
                Text(notice).foregroundStyle(palette.muted)
                Spacer()
                tool("xmark", "关闭提示", navigation.dismissFile)
            } else if let command = navigation.focus {
                let color = command.failed ? palette.failure : palette.tint
                Image(systemName: command.failed ? "exclamationmark.circle" : "chevron.right").foregroundStyle(color)
                Text("#\(command.id)").foregroundStyle(color)
                Text(command.status.map { $0 == 0 ? "完成" : "退出码 \($0)" } ?? "运行中").foregroundStyle(color)
                Text(TerminalSession.abbreviate(command.directory)).foregroundStyle(palette.muted)
                    .truncationMode(.middle).privacySensitive()
                Spacer(minLength: 1)
                tool("rectangle.stack", "查看命令块 · ⌘B") { model.show(.blocks) }
                tool("chevron.up", "上一条命令 · ⇧⌘↑") { navigation.jump(.previous) }
                tool("chevron.down", "下一条命令 · ⇧⌘↓") { navigation.jump(.next) }
                tool("exclamationmark.circle", "最近失败 · ⇧⌘J") { navigation.jump(.lastFailure) }
                tool("arrow.down.to.line", "回到底部", navigation.resume)
            }
        }
        .lineLimit(1).font(.system(size: 11, weight: .medium))
        .foregroundStyle(palette.text)
    }

    private func tool(_ icon: String, _ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 12, weight: .medium))
                .frame(width: 22, height: 24).contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(title).help(title)
    }
}
