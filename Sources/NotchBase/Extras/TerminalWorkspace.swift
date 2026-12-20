import SwiftUI

/// 终端保持固定的内容区。查找和普通状态使用同一行，切换时不触发 PTY 重排。
struct TerminalWorkspace: View {
    @ObservedObject var model: TerminalModule
    private var palette: TerminalPalette { model.options.theme.palette }

    var body: some View {
        VStack(spacing: 0) {
            header
            if let tab = model.selected {
                VStack(spacing: 0) {
                    TerminalPanes(model: model, palette: palette)
                    TerminalStatus(model: model, tab: tab, find: model.find, navigation: tab.navigation, palette: palette)
                }
                .opacity(model.deck == nil ? 1 : 0)
                .allowsHitTesting(model.deck == nil)
                .accessibilityHidden(model.deck != nil)
                .overlay {
                    switch model.deck {
                    case .blocks: TerminalBlockReader(model: model, tab: tab)
                    case .projects: TerminalProjectBrowser(model: model)
                    case nil: EmptyView()
                    }
                }
            } else {
                Spacer()
                if model.restoring != nil { ProgressView("正在打开工作区…").controlSize(.small) }
                Spacer()
            }
        }
        // 最小尺寸由 AppKit 宿主根据屏幕可用空间决定。
        .frame(minWidth: 0, idealWidth: model.workspaceInitialSize.width,
               maxWidth: .infinity, minHeight: 0,
               idealHeight: model.workspaceInitialSize.height, maxHeight: .infinity)
        .background(palette.background)
        .foregroundStyle(palette.text)
        .tint(palette.tint)
        .environment(\.colorScheme, model.options.theme == .paper ? .light : .dark)
        .alert("重命名标签", isPresented: Binding(get: { model.pendingRename != nil },
            set: { if !$0 { model.pendingRename = nil } }), presenting: model.pendingRename) { tab in
            TextField(tab.directoryName, text: $model.draftName)
            Button("取消", role: .cancel) {}
            Button("保存") { tab.rename(model.draftName) }
        } message: { _ in
            Text("名称仅保留到会话结束，最多 24 个字。留空可恢复显示目录名。")
        }
        .alert("结束这个会话？", isPresented: Binding(get: { model.pendingClose != nil },
            set: { if !$0 { model.pendingClose = nil } }), presenting: model.pendingClose) { tab in
            Button("取消", role: .cancel) {}
            Button("结束会话", role: .destructive) { model.end(tab) }
        } message: { tab in
            Text("在「\(tab.displayName)」中运行的命令可能中断。按 ⌘W 可关窗并保留全部会话。")
        }
    }

    private var header: some View {
        GeometryReader { geometry in
            if let deck = model.deck {
                HStack(spacing: 10) {
                    Color.clear.frame(width: 85)
                    Label(deck == .blocks ? "命令块" : "项目工作区",
                          systemImage: deck == .blocks ? "rectangle.stack" : "square.stack.3d.up")
                        .font(.system(size: 13, weight: .semibold)).foregroundStyle(palette.tint)
                    if let tab = model.selected {
                        Text(tab.displayName).foregroundStyle(palette.muted).font(.system(size: 12))
                            .lineLimit(1).truncationMode(.middle)
                    }
                    WindowDragArea().frame(maxWidth: .infinity).layoutPriority(-1)
                    Button { model.show(nil) } label: {
                        HStack(spacing: 6) {
                            Text("返回终端")
                            Text("esc").font(.system(size: 10, weight: .medium)).padding(.horizontal, 4)
                                .background(palette.muted.opacity(0.14), in: RoundedRectangle(cornerRadius: 3))
                        }
                        .font(.system(size: 12, weight: .medium))
                    }.fixedSize().buttonStyle(.plain).disabled(model.restoring != nil)
                }
                .frame(height: 40).padding(.trailing, 17)
            } else {
                titleBar(compact: model.tabs.count == 3 && geometry.size.width < 700)
                    .disabled(model.restoring != nil)
            }
        }
        .frame(height: 40)
        .background(palette.bar)
    }

    private func titleBar(compact: Bool) -> some View {
        HStack(spacing: 0) {
            // 为系统窗口按钮保留位置，空白区域可以拖动窗口。
            Color.clear.frame(width: 86)
            ForEach(Array(model.tabs.enumerated()), id: \.element.id) { index, tab in
                TerminalTab(model: model, tab: tab, slot: index + 1, palette: palette, compact: compact)
                    .frame(minWidth: compact ? 58 : 94, maxWidth: 191)
            }
            WindowDragArea().frame(minWidth: 18, maxWidth: .infinity).layoutPriority(-1)
            HStack(spacing: 2) {
                if model.options.commandMarks, let tab = model.selected {
                    TerminalTool(icon: "clock.arrow.circlepath", label: "命令导航 · ⌘Y") {
                        model.historyVisible.toggle()
                    }
                    .popover(isPresented: $model.historyVisible, arrowEdge: .bottom) {
                        TerminalCommandList(model: model, tab: tab)
                    }
                }
                TerminalTool(icon: "magnifyingglass", label: "查找输出 · ⌘F", action: model.openFind)
                TerminalPaneMenu(model: model, palette: palette)
                TerminalTool(icon: "square.stack.3d.up", label: "项目工作区 · ⇧⌘P") { model.show(.projects) }
                TerminalProfileMenu(model: model).tint(palette.muted)
                if !compact || model.canCreate {
                    TerminalTool(icon: "plus", label: model.canCreate ? "新建标签 · ⌘T" : "最多保留三个标签",
                                 action: model.newSession)
                        .disabled(!model.canCreate).opacity(model.canCreate ? 1 : 0.38)
                }
            }
            .foregroundStyle(palette.muted)
            .padding(.trailing, 12)
        }
        .frame(height: 40)
    }
}

private struct TerminalTab: View {
    @ObservedObject var model: TerminalModule
    let tab: TerminalSession
    let slot: Int
    let palette: TerminalPalette
    let compact: Bool
    @State private var hover = false
    private var selected: Bool { model.selection == tab.id }
    private var marker: String {
        if !tab.isLive { return "stop.circle" }
        if tab.alertOnce { return "bell.fill" }
        if tab.isBusy { return "hourglass" }
        if let split = model.split, split.peer(tab.id) != nil {
            if split.direction == .columns {
                return split.first == tab.id ? "rectangle.lefthalf.filled" : "rectangle.righthalf.filled"
            }
            return split.first == tab.id ? "rectangle.tophalf.filled" : "rectangle.bottomhalf.filled"
        }
        return "chevron.right"
    }

    var body: some View {
        HStack(spacing: 3) {
            Button { model.select(tab) } label: {
                HStack(spacing: compact ? 4 : 8) {
                    Image(systemName: marker)
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(selected ? palette.tint : palette.muted)
                    Text(tab.displayName).font(.system(size: 12, weight: selected ? .semibold : .medium))
                        .truncationMode(.middle).lineLimit(1)
                    Spacer(minLength: 0)
                    if tab.hasOutput && !model.visibleSessions.contains(where: { $0 === tab }) {
                        Circle().fill(palette.tint).frame(width: 6, height: 6)
                    }
                }
                .foregroundStyle(selected ? palette.text : palette.muted)
                .padding(.leading, compact ? 8 : 14)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
            }
            .accessibilityValue(tab.hasOutput ? "有新输出" : (tab.isLive ? "运行中" : "已退出"))
            .accessibilityAddTraits(selected ? .isSelected : [])
            .help(tab.directory + " · ⌘\(slot)")
            if !compact || hover || !tab.isLive {
                Button { model.requestClose(tab) } label: {
                    ZStack {
                        if hover || !tab.isLive {
                            Image(systemName: "xmark").font(.system(size: 10, weight: .semibold))
                        } else {
                            Text("⌘\(slot)").font(.system(size: 10, weight: .medium))
                        }
                    }
                    .foregroundStyle(palette.muted)
                    .frame(width: 25, height: 26)
                    .contentShape(Rectangle())
                }
                .accessibilityLabel(tab.isLive ? "结束会话 \(tab.displayName)" : "关闭标签 \(tab.displayName)")
                .help(tab.isLive ? "结束会话…" : "关闭标签")
                .padding(.trailing, compact ? 1 : 7)
            }
        }
        .buttonStyle(.plain)
        .background(selected ? palette.background : palette.text.opacity(hover ? 0.06 : 0))
        .overlay(alignment: .bottom) {
            if selected { Rectangle().fill(palette.tint).frame(height: 2) }
        }
        .overlay(alignment: .trailing) {
            if !selected { Rectangle().fill(palette.muted.opacity(0.18)).frame(width: 1, height: 16) }
        }
        .contextMenu {
            Button("重命名标签…") { model.requestRename(tab) }
            if !tab.nickname.isEmpty { Button("恢复目录名") { tab.rename("") } }
            Divider()
            Button(tab.isLive ? "结束会话…" : "关闭标签") { model.requestClose(tab) }
        }
        .onHover { hover = $0 }
        .animateChange(.feedback, for: hover)
        .animateChange(.feedback, for: selected)
    }
}

private struct TerminalStatus: View {
    @ObservedObject var model: TerminalModule
    @ObservedObject var tab: TerminalSession
    @ObservedObject var find: TerminalFind
    @ObservedObject var navigation: TerminalNavigation
    let palette: TerminalPalette

    var body: some View {
        Group {
            if find.isVisible {
                TerminalFindBar(find: find)
            } else if navigation.isPresenting {
                TerminalInspectionBar(model: model, navigation: navigation, palette: palette, tab: tab)
            } else {
                HStack(spacing: 10) {
                    HStack(spacing: 6) {
                        Image(systemName: tab.isLive ? "terminal" : "stop.circle")
                        Text(tab.isLive ? "zsh" : "已退出 · \(tab.status.map(String.init) ?? "—")")
                    }
                    .foregroundStyle(tab.isLive ? palette.tint : palette.muted)
                    .fixedSize()
                    Rectangle().fill(palette.muted.opacity(0.35)).frame(width: 1, height: 11)
                    if let problem = model.problem {
                        Text(problem).foregroundStyle(.orange)
                    } else {
                        Text(tab.abbreviatedPath).truncationMode(.middle)
                            .help(tab.directory).privacySensitive()
                    }
                    Spacer(minLength: 6)
                    if tab.isLive {
                        if model.options.commandMarks, let result = tab.result, result.code != 0 {
                            Button { model.navigate(.lastFailure) } label: {
                                TerminalCommandStatus(tab: tab, accent: palette.tint, detail: palette.failure)
                            }
                            .buttonStyle(.plain).help("定位最近失败的命令 · ⇧⌘J")
                        } else {
                            TerminalCommandStatus(tab: tab, accent: palette.tint, detail: palette.muted)
                        }
                    }
                    Text(tab.grid).monospacedDigit().fixedSize().help("列 × 行")
                    Menu {
                        if model.options.commandMarks {
                            Button("查看命令块     ⌘B") { model.show(.blocks) }
                            Button("上一条命令     ⇧⌘↑") { model.navigate(.previous) }
                            Button("下一条命令     ⇧⌘↓") { model.navigate(.next) }
                            Button("最近失败     ⇧⌘J") { model.navigate(.lastFailure) }
                            Button("上一次失败     ⌃⌘↑") { model.navigate(.previousFailure) }
                            Button("下一次失败     ⌃⌘↓") { model.navigate(.nextFailure) }
                        }
                        Button("识别选中路径     ⇧⌘L") { navigation.inspectSelection() }
                        Divider()
                        if tab.isLive {
                            Button(tab.alertOnce ? "取消本次提醒     ⌥⌘A" : "本次完成时提醒     ⌥⌘A") {
                                tab.toggleAlert()
                            }.disabled(!tab.canTrack)
                            Toggle("后台命令满 5 秒后完成时提醒", isOn: $model.options.alertLongCommands)
                            Divider()
                        }
                        Picker("配色", selection: $model.options.theme) {
                            ForEach(TerminalTheme.allCases, id: \.self) { theme in
                                Text(theme.title).tag(theme)
                            }
                        }
                        Divider()
                        Button("放大文字     ⌘+") { model.zoom(1) }.disabled(model.options.fontSize >= 19)
                        Button("缩小文字     ⌘−") { model.zoom(-1) }.disabled(model.options.fontSize <= 11)
                        Button("默认字号     ⌘0") { model.options.fontSize = TerminalModule.Options().fontSize }
                        Divider()
                        Button("重命名标签…     ⌘I") { model.requestRename(tab) }
                        Button("关窗并保留会话     ⌘W") { tab.view.window?.performClose(nil) }
                        Button(tab.isLive ? "结束会话…" : "关闭标签") { model.requestClose(tab) }
                    } label: {
                        Image(systemName: "ellipsis").frame(width: 24, height: 24)
                    }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .accessibilityLabel("终端选项").help("配色、字号与会话")
                }
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .foregroundStyle(palette.muted).lineLimit(1)
            }
        }
        .padding(.leading, 17).padding(.trailing, 12)
        .frame(height: 32)
        .background(palette.bar)
        .overlay(alignment: .top) { Rectangle().fill(palette.muted.opacity(0.12)).frame(height: 1) }
    }
}

struct TerminalCommandStatus: View {
    // 传递状态值。仅有会话引用时，SwiftUI 可能复用上一次命令的结果。
    private let alert: Bool
    private let busy: Bool
    private let result: TerminalSession.Result?
    let accent: Color
    let detail: Color

    init(tab: TerminalSession, accent: Color, detail: Color) {
        alert = tab.alertOnce
        busy = tab.isBusy
        result = tab.result
        self.accent = accent
        self.detail = detail
    }

    var body: some View {
        HStack(spacing: 5) {
            if alert {
                Image(systemName: "bell.fill").foregroundStyle(accent)
                    .accessibilityLabel("本次完成时提醒")
            }
            if busy {
                Text("运行中").foregroundStyle(accent)
            } else if let result {
                Image(systemName: result.code == 0 ? "checkmark" : "exclamationmark.circle")
                    .foregroundStyle(result.code == 0 ? accent : Color.orange)
                Text(result.label).monospacedDigit().foregroundStyle(detail)
            } else if alert {
                Text("等待命令")
            }
        }
        .font(.system(size: 11, weight: .medium))
        .fixedSize()
    }
}

private struct TerminalTool: View {
    let icon: String
    let label: String
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .medium))
                .frame(width: 29, height: 28)
                .background(.primary.opacity(hover ? 0.1 : 0), in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }.animateChange(.feedback, for: hover)
        .help(label).accessibilityLabel(label)
    }
}

private struct WindowDragArea: NSViewRepresentable {
    final class Handle: NSView {
        override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }
    }

    func makeNSView(context: Context) -> Handle { Handle() }
    func updateNSView(_ view: Handle, context: Context) {}
}
