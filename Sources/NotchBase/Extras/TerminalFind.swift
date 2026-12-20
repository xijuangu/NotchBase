import AppKit
import SwiftUI
@preconcurrency import SwiftTerm

/// 查找只关联当前视图。使用 SwiftTerm 的缓冲区搜索，不接触系统查找粘贴板。
@MainActor
final class TerminalFind: ObservableObject {
    @Published private(set) var isVisible = false
    @Published private(set) var summary = ""
    @Published fileprivate var focusRequest = UUID()
    @Published var query = "" {
        didSet {
            guard query != oldValue else { return }
            scheduleSearch()
        }
    }

    private weak var surface: TerminalSurface?
    private var pending: Task<Void, Never>?

    deinit { pending?.cancel() }

    func open(_ surface: TerminalSurface) {
        if self.surface !== surface {
            close(restoreFocus: false)
            self.surface = surface
        }
        isVisible = true
        focusRequest = UUID()
    }

    func close(restoreFocus: Bool = true) {
        pending?.cancel()
        pending = nil
        guard isVisible else { return }
        let target = surface
        surface = nil
        isVisible = false
        query = ""
        summary = ""
        target?.clearSearch()
        if restoreFocus, let target { target.window?.makeFirstResponder(target) }
    }

    private func scheduleSearch() {
        pending?.cancel()
        pending = nil
        guard isVisible, let surface else { return }
        summary = ""
        guard !query.isEmpty else { surface.clearSearch(); return }
        surface.selectNone()
        pending = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
            guard !Task.isCancelled else { return }
            self?.pending = nil
            self?.advance()
        }
    }

    func advance(backwards: Bool = false) {
        pending?.cancel()
        pending = nil
        guard isVisible, let surface, !query.isEmpty else { return }
        var found = backwards ? surface.findPrevious(query) : surface.findNext(query)
        // 首个匹配恰在缓冲区末行时，上游的反向查找可能要从末尾重新开始。
        if backwards && !found {
            surface.clearSearch()
            found = surface.findPrevious(query)
        }
        guard found else { summary = "无结果"; return }
        // 长日志只定位，避免每次 ⌘G 都从首行重新扫描和统计。
        if surface.terminal.bufferLine(atRow: 512) != nil { summary = "已定位"; return }
        let match = surface.searchMatchSummary(query, limit: 1001)
        if match.total > 1000 {
            summary = match.index > 0 && match.index <= 1000 ? "\(match.index)/1000+" : "1000+"
        } else {
            summary = "\(match.index)/\(match.total)"
        }
    }
}

struct TerminalFindBar: View {
    @ObservedObject var find: TerminalFind

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary).accessibilityHidden(true)
            TerminalSearchField(query: $find.query, prompt: "查找终端输出", request: find.focusRequest,
                                submit: { find.advance(backwards: NSApp.currentEvent?.modifierFlags.contains(.shift) == true) },
                                cancel: { find.close() })
                .frame(maxWidth: .infinity, minHeight: 18)
            Text(find.summary)
                .monospacedDigit().font(.caption).foregroundStyle(.secondary)
                .lineLimit(1).fixedSize()
            Divider().frame(height: 14)
            control("chevron.up", "上一项 · ⇧⌘G") { find.advance(backwards: true) }
                .disabled(find.query.isEmpty)
            control("chevron.down", "下一项 · ⌘G") { find.advance() }
                .disabled(find.query.isEmpty)
            control("xmark", "关闭查找 · Esc") { find.close() }
        }
        .font(.system(size: 12))
        .frame(height: 32)
    }

    private func control(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .medium))
                .frame(width: 22, height: 22).contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .help(label).accessibilityLabel(label)
    }
}

/// 只在输入框中接收 Return 和 Esc，候选词还在组合时交还给输入法。
struct TerminalSearchField: NSViewRepresentable {
    @Binding var query: String
    let prompt: String
    var request: UUID?
    var step: ((Int) -> Void)?
    let submit: () -> Void
    let cancel: () -> Void

    func makeNSView(context: Context) -> Field {
        let field = Field(frame: .zero)
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.usesSingleLineMode = true
        field.lineBreakMode = .byTruncatingTail
        field.font = .systemFont(ofSize: 12)
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.delegate = field
        return field
    }

    func updateNSView(_ field: Field, context: Context) {
        let refocus = field.input?.request != request
        field.input = self
        if field.placeholderString != prompt {
            field.placeholderString = prompt
            field.setAccessibilityLabel(prompt)
        }
        if !field.isComposing && field.stringValue != query { field.stringValue = query }
        if refocus { field.focusWhenReady() }
    }

    static func dismantleNSView(_ field: Field, coordinator: ()) { field.input = nil }

    final class Field: NSTextField, NSTextFieldDelegate {
        var input: TerminalSearchField?
        var isComposing: Bool { (currentEditor() as? NSTextView)?.hasMarkedText() == true }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil { focusWhenReady() }
        }

        func focusWhenReady() {
            DispatchQueue.main.async { [weak self] in
                guard let self, input != nil,
                      let window, window.attachedSheet == nil else { return }
                if !isComposing && window.makeFirstResponder(self) { selectText(nil) }
            }
        }

        func controlTextDidChange(_ notification: Notification) {
            guard !isComposing else { return }
            input?.query = stringValue
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
            guard !textView.hasMarkedText(), let input else { return false }
            switch command {
            case #selector(NSResponder.cancelOperation(_:)):
                input.cancel()
            case #selector(NSResponder.insertNewline(_:)):
                input.submit()
            case #selector(NSResponder.moveUp(_:)), #selector(NSResponder.moveDown(_:)):
                guard let step = input.step else { return false }
                step(command == #selector(NSResponder.moveUp(_:)) ? -1 : 1)
            default:
                return false
            }
            return true
        }
    }
}
