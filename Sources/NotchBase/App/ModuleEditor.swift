import AppKit
import SwiftUI

/// 与刘海窗口分离。仅响应用户主动选择的操作，避免普通悬停、翻页和投放抢走焦点。
@MainActor
final class ModuleEditor: NSObject, ModuleEditorPresenting, NSWindowDelegate {
    private var owner: String?
    private var window: NSPanel?

    func open(owner: String, title: String, content: AnyView) -> Bool {
        if let window {
            guard self.owner == owner else { return false }
            NSApp.activate()
            window.makeKeyAndOrderFront(nil)
            return false
        }
        let root = content.padding(20).frame(minWidth: 320, maxWidth: 640)
            .onExitCommand { [weak self] in self?.close(owner: owner) }
        let host = NSHostingController(rootView: root)
        let panel = EditorPanel(contentViewController: host)
        panel.styleMask = [.titled, .closable, .resizable]
        panel.title = title
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.delegate = self
        panel.contentMinSize = NSSize(width: 320, height: 110)
        let size = host.view.fittingSize
        panel.setContentSize(NSSize(width: min(640, max(320, size.width)),
                                    height: min(480, max(110, size.height))))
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

    func windowWillClose(_ notification: Notification) {
        guard let closed = notification.object as? NSWindow, closed === window else { return }
        closed.delegate = nil
        window = nil
        owner = nil
    }
}

private final class EditorPanel: NSPanel {
    override var canBecomeKey: Bool { true }

    // 菜单栏应用没有系统「编辑」菜单。只在此窗口内把编辑快捷键交给当前文本控件。
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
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
