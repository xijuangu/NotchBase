import SwiftUI

/// 分屏只引用已有会话，不拥有进程。切换焦点不会交换左右或上下顺序。
struct TerminalSplit: Equatable {
    enum Direction {
        case columns, rows
        var icon: String { self == .columns ? "rectangle.split.2x1" : "rectangle.split.1x2" }
    }
    let first: UUID
    let second: UUID
    var direction: Direction
    var maximized = false
    var fraction: CGFloat = 0.5

    func peer(_ id: UUID) -> UUID? {
        if id == first { return second }
        return id == second ? first : nil
    }

    func clamped(_ proposed: CGFloat, extent: CGFloat) -> CGFloat {
        let minimum = min(0.5, (direction == .columns ? 220 : 96) / max(1, extent))
        return min(1 - minimum, max(minimum, proposed))
    }
}

extension TerminalModule {
    func partner(of tab: TerminalSession) -> TerminalSession? {
        guard let id = split?.peer(tab.id) else { return nil }
        return tabs.first { $0.id == id }
    }

    var activeSplit: TerminalSplit? {
        guard let selection, split?.peer(selection) != nil else { return nil }
        return split
    }

    var visibleSessions: [TerminalSession] {
        guard let selected else { return [] }
        guard let pair = activeSplit, !pair.maximized, let peer = partner(of: selected) else { return [selected] }
        return pair.first == selected.id ? [selected, peer] : [peer, selected]
    }

    func divide(_ direction: TerminalSplit.Direction, with other: TerminalSession? = nil) {
        guard let tab = selected else { return }
        if let other {
            guard other !== tab, tabs.contains(where: { $0 === other }) else { return }
            split = TerminalSplit(first: tab.id, second: other.id, direction: direction)
            select(other)
        } else if var current = activeSplit {
            current.direction = direction
            current.maximized = false
            split = current
        } else {
            // 只使用用户选定的启动目录，不把终端输出里的路径交给新进程。
            guard let fresh = createSession(in: tab.folder) else { return }
            split = TerminalSplit(first: tab.id, second: fresh.id, direction: direction)
        }
    }

    func handlePaneKey(flags: NSEvent.ModifierFlags, key: String?, code: UInt16) -> Bool {
        if key == "d", flags == .command || flags == [.command, .shift] {
            guard canCreate || activeSplit != nil else { return false }
            divide(flags.contains(.shift) ? .rows : .columns)
            return true
        }
        guard let current = activeSplit, let tab = selected, let peer = partner(of: tab) else { return false }
        if flags == [.command, .shift], code == 36 || code == 76 {
            split?.maximized.toggle()
        } else if flags == .command, key == "[" || key == "]" {
            select(peer)
        } else if flags == [.command, .option] {
            let direction: (UInt16, UInt16) = current.direction == .columns ? (123, 124) : (126, 125)
            guard code == direction.0 || code == direction.1 else { return false }
            if (code == direction.0) != (tab.id == current.first) { select(peer) }
        } else { return false }
        return true
    }
}

struct TerminalPanes: View {
    @ObservedObject var model: TerminalModule
    let palette: TerminalPalette

    var body: some View {
        GeometryReader { geo in
            let sessions = model.visibleSessions
            let divided = sessions.count == 2
            let columns = model.split?.direction == .columns
            let extent = columns ? geo.size.width : geo.size.height
            let fraction = model.split.map { $0.clamped($0.fraction, extent: extent) } ?? 0.5
            let cut = (extent * fraction).rounded()
            ZStack(alignment: .topLeading) {
                ForEach(sessions) { session in
                    let first = session.id == model.split?.first
                    let length = first ? cut : extent - cut
                    let x = divided && columns && !first ? cut : 0
                    let y = divided && !columns && !first ? cut : 0
                    EmbeddedTerminal(session: session)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .overlay { TerminalFeedback(navigation: session.navigation, palette: palette) }
                        .padding(.leading, 17).padding(.trailing, 10)
                        .padding(.top, 13).padding(.bottom, divided && !columns && first ? 9 : 4)
                        .frame(width: divided && columns ? length : geo.size.width,
                               height: divided && !columns ? length : geo.size.height)
                        .clipped()
                        .overlay {
                            if divided && !session.isSelected {
                                palette.bar.opacity(0.15).allowsHitTesting(false)
                            }
                        }
                        .offset(x: x, y: y)
                }
                if divided {
                    PaneDivider(model: model, palette: palette, columns: columns,
                                extent: extent, fraction: fraction)
                        .frame(width: columns ? 9 : geo.size.width, height: columns ? geo.size.height : 9)
                        .offset(x: columns ? cut - 4.5 : 0, y: columns ? 0 : cut - 4.5)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
        }
    }
}

private struct PaneDivider: View {
    @ObservedObject var model: TerminalModule
    let palette: TerminalPalette
    let columns: Bool
    let extent: CGFloat
    let fraction: CGFloat
    @State private var hover = false

    var body: some View {
        ZStack {
            Rectangle().fill(hover ? palette.tint.opacity(0.8) : palette.muted.opacity(0.3))
                .frame(width: columns ? 1 : nil, height: columns ? nil : 1)
            Capsule().fill(hover ? palette.tint : palette.muted.opacity(0.8))
                .frame(width: columns ? 3 : 30, height: columns ? 30 : 3)
            DividerHandle(columns: columns, extent: extent, fraction: fraction, adjust: adjust)
        }
        .contentShape(Rectangle())
        .onHover { hover = $0 }.animateChange(.feedback, for: hover)
        .accessibilityElement()
        .accessibilityLabel(columns ? "左侧窗格宽度" : "上方窗格高度")
        .accessibilityValue("\(Int((fraction * 100).rounded()))%")
        .accessibilityAdjustableAction { adjust(fraction + ($0 == .increment ? 0.05 : -0.05)) }
        .help("拖动调整分屏，双击均分")
    }

    private func adjust(_ proposed: CGFloat) {
        guard let split = model.activeSplit else { return }
        let value = split.clamped(proposed, extent: extent)
        if value != split.fraction { model.split?.fraction = value }
    }

    /// 在两个原生终端之间直接接收鼠标，按窗口坐标算位移。拖动过程中控件本身也在移动。
    private struct DividerHandle: NSViewRepresentable {
        let columns: Bool
        let extent: CGFloat
        let fraction: CGFloat
        let adjust: (CGFloat) -> Void

        final class Handle: NSView {
            var columns = true
            var fraction: CGFloat = 0.5
            var extent: CGFloat = 1
            var adjust: ((CGFloat) -> Void)?
            private var anchor: (point: NSPoint, fraction: CGFloat)?
            override var mouseDownCanMoveWindow: Bool { false }

            override func resetCursorRects() {
                addCursorRect(bounds, cursor: columns ? .resizeLeftRight : .resizeUpDown)
            }
            override func mouseDown(with event: NSEvent) {
                if event.clickCount == 2 {
                    anchor = nil
                    adjust?(0.5)
                } else {
                    anchor = (event.locationInWindow, fraction)
                }
            }
            override func mouseDragged(with event: NSEvent) {
                guard let anchor, extent > 0 else { return }
                let point = event.locationInWindow
                let delta = columns ? point.x - anchor.point.x : anchor.point.y - point.y
                let proposed = ((anchor.fraction * extent + delta).rounded()) / extent
                adjust?(proposed)
            }
            override func mouseUp(with event: NSEvent) { anchor = nil }
        }

        func makeNSView(context: Context) -> Handle { Handle() }
        func updateNSView(_ view: Handle, context: Context) {
            view.adjust = adjust
            view.fraction = fraction
            view.extent = extent
            if view.columns != columns {
                view.columns = columns
                view.window?.invalidateCursorRects(for: view)
            }
        }
    }
}

struct TerminalPaneMenu: View {
    @ObservedObject var model: TerminalModule
    let palette: TerminalPalette
    @State private var hover = false

    var body: some View {
        let pair = model.activeSplit
        Menu {
            if pair != nil || model.canCreate {
                Button("左右分屏     ⌘D") { model.divide(.columns) }
                Button("上下分屏     ⇧⌘D") { model.divide(.rows) }
            }
            if let pair, let tab = model.selected, let other = model.partner(of: tab) {
                Divider()
                Button("切换窗格     ⌘]") { model.select(other) }
                Button(pair.maximized ? "还原分屏     ⇧⌘↩" : "放大当前窗格     ⇧⌘↩") {
                    model.split?.maximized.toggle()
                }
                Button("均分窗格") { model.split?.fraction = 0.5 }.disabled(pair.maximized)
                Button("取消分屏并保留标签") { model.split = nil }
            }
            let peers = Array(model.tabs.enumerated()).filter {
                $0.element.id != model.selection && pair?.peer($0.element.id) == nil
            }
            if !peers.isEmpty {
                Divider()
                ForEach(peers, id: \.element.id) { index, tab in
                    Menu("与标签 \(index + 1) · \(tab.displayName) 分屏") {
                        Button("左右分屏") { model.divide(.columns, with: tab) }
                        Button("上下分屏") { model.divide(.rows, with: tab) }
                    }
                }
            }
        } label: {
            Image(systemName: pair?.direction.icon ?? "rectangle.split.2x1")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(pair == nil ? palette.muted : palette.tint)
                .frame(width: 29, height: 28)
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden)
        .frame(width: 29, height: 28)
        .tint(pair == nil ? palette.muted : palette.tint)
        .background(.primary.opacity(hover ? 0.1 : 0), in: RoundedRectangle(cornerRadius: 6))
        .onHover { hover = $0 }.animateChange(.feedback, for: hover)
        .accessibilityLabel("分屏与窗格").help("左右分屏 ⌘D · 上下分屏 ⇧⌘D")
    }
}
