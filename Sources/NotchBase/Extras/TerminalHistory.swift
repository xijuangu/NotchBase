import SwiftUI

struct TerminalInteractionPreferences: View {
    @ObservedObject var model: TerminalModule

    @State private var clearing = false

    var body: some View {
        PreferenceGroup("命令历史") {
            PreferenceRow { PreferenceToggle("在当前会话标记命令位置", isOn: $model.options.commandMarks) }
            Divider()
            PreferenceRow { PreferenceToggle("显示并搜索命令文本", isOn: $model.options.commandTitles) }
                .disabled(!model.options.commandMarks)
            if model.options.commandMarks && model.options.commandTitles {
                Divider()
                PreferenceRow {
                    Text("隐藏前缀").fixedSize()
                    TextField("例如 ssh, curl", text: Binding(get: { model.options.excludedPrefixes },
                        set: { model.options.excludedPrefixes = String($0.prefix(256)) }))
                }
            }
            if !model.options.favorites.isEmpty {
                Divider()
                PreferenceRow {
                    Text("本机收藏 · \(model.options.favorites.count) 条")
                    Spacer()
                    Button("清空…") { clearing = true }
                        .confirmationDialog("清空所有已收藏的命令？", isPresented: $clearing) {
                            Button("清空收藏", role: .destructive) { model.options.favorites = [] }
                        }
                }
            }
        }
        Text("⌘K 搜索，⌘Y 查看当前标签。前导空格、常见凭据和自定前缀会隐藏命令文本。前缀用逗号分隔。只有主动收藏的命令会以明文保存在本机。")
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
        Text("⌘ 点按路径后按 ⇧⌘O 打开。拖入只插入路径。")
            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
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
