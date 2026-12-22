import AppKit
import SwiftUI

/// 与刘海窗口分离。仅响应用户主动选择的操作，避免普通悬停、翻页和投放抢走焦点。
@MainActor
final class ModuleEditor: NSObject, ModuleEditorPresenting, NSWindowDelegate {
    var isEditing: Bool { window != nil }
    private var owner: String?
    private var window: EditorPanel?
    private let closeWarning: (String) -> String?

    init(closeWarning: @escaping (String) -> String? = { _ in nil }) {
        self.closeWarning = closeWarning
    }

    func open(owner: String, title: String, content: AnyView) -> Bool {
        if let window {
            guard self.owner == owner else { return false }
            NSApp.activate()
            window.makeKeyAndOrderFront(nil)
            return false
        }
        let host = NSHostingController(rootView: content.padding(20)
            .onExitCommand { [weak self] in self?.window?.performClose(nil) })
        let panel = EditorPanel(contentViewController: host)
        panel.styleMask = [.titled, .closable, .resizable]
        panel.title = title
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.delegate = self
        let size = host.view.fittingSize
        // 尊重模块声明的最小尺寸，缩小窗口时保留日期、保存等操作。
        let minimum = host.sizeThatFits(in: .zero)
        panel.contentMinSize = NSSize(width: min(960, max(320, minimum.width)),
                                      height: min(640, max(110, minimum.height)))
        panel.setContentSize(NSSize(width: min(960, max(320, size.width)),
                                    height: min(640, max(110, size.height))))
        panel.center()
        self.owner = owner
        window = panel
        NSApp.activate()
        panel.makeKeyAndOrderFront(nil)
        return true
    }

    func close(owner: String) {
        if owner == self.owner { window?.close() }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard let window, sender === window else { return true }
        if let owner, let warning = closeWarning(owner) {
            guard window.attachedSheet == nil else { return false }
            let alert = NSAlert()
            alert.messageText = "放弃未保存的更改？"
            alert.informativeText = warning
            alert.addButton(withTitle: "继续编辑")
            alert.addButton(withTitle: "放弃更改").hasDestructiveAction = true
            alert.beginSheetModal(for: window) { [weak window] response in
                if response == .alertSecondButtonReturn { window?.close() }
            }
            return false
        }
        return true
    }

    func windowWillClose(_ notification: Notification) {
        guard let closed = notification.object as? NSWindow, closed === window else { return }
        closed.delegate = nil
        // 立即从窗口移除表单，触发 onDisappear，避免仍被 AppKit 引用的窗口保留编辑状态。
        closed.contentViewController = nil
        closed.contentView = nil
        window = nil
        owner = nil
    }
}

final class EditorPanel: NSPanel {
    override var canBecomeKey: Bool { true }

    // 菜单栏应用没有系统「编辑」菜单。只在此窗口内把编辑快捷键交给当前文本控件。
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if attachedSheet == nil {
            if flags == .command && event.charactersIgnoringModifiers == "w" {
                performClose(nil)
                return true
            }
        }
        if flags == .command, let responder = firstResponder as? NSTextView {
            switch event.charactersIgnoringModifiers {
            case "x": responder.cut(nil)
            case "c": responder.copy(nil)
            case "v": responder.paste(nil)
            case "a": responder.selectAll(nil)
            case "z": responder.undoManager?.undo()
            default: return super.performKeyEquivalent(with: event)
            }
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}
