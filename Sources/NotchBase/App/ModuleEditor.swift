import AppKit
import SwiftUI

/// 与刘海窗口分离。仅响应用户主动选择的操作，避免普通悬停、翻页和投放抢走焦点。
@MainActor
final class ModuleEditor: NSObject, ModuleEditorPresenting, NSWindowDelegate {
    private var owner: String?
    private var window: EditorPanel?
    private let workspaceForID: (String) -> (any WorkspaceModule)?

    init(workspaceForID: @escaping (String) -> (any WorkspaceModule)? = { _ in nil }) {
        self.workspaceForID = workspaceForID
    }

    func open(owner: String, title: String, content: AnyView) -> Bool {
        if let window {
            guard self.owner == owner else { return false }
            NSApp.activate()
            window.makeKeyAndOrderFront(nil)
            return false
        }
        let panel = makePanel(title: title, content: content, workspace: workspaceForID(owner))
        self.owner = owner
        window = panel
        NSApp.activate()
        panel.makeKeyAndOrderFront(nil)
        return true
    }

    /// 分开配置普通表单和占满窗口的工作区，避免让非交互面板取得焦点。
    func makePanel(title: String, content: AnyView, workspace: (any WorkspaceModule)?) -> EditorPanel {
        let root = workspace == nil
            ? AnyView(content.padding(20).frame(minWidth: 320)
                .onExitCommand { [weak self] in self?.window?.close() })
            : content
        let host = NSHostingController(rootView: root)
        let panel = EditorPanel(contentViewController: host)
        panel.styleMask = [.titled, .closable, .resizable]
        panel.title = title
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.delegate = self
        panel.workspace = workspace
        if let workspace {
            host.safeAreaRegions = []
            host.sizingOptions = []
            panel.styleMask.formUnion([.fullSizeContentView, .miniaturizable])
            panel.titleVisibility = .hidden
            panel.titlebarAppearsTransparent = true
            panel.titlebarSeparatorStyle = .none
            panel.tabbingMode = .disallowed
            panel.contentMinSize = workspace.workspaceMinimumSize
            panel.setContentSize(workspace.workspaceInitialSize)
            panel.center()
            panel.setFrameAutosaveName("NotchBase.Workspace." + workspace.id)
        } else {
            panel.contentMinSize = NSSize(width: 320, height: 110)
            let size = host.view.fittingSize
            panel.setContentSize(NSSize(width: min(960, max(320, size.width)),
                                        height: min(640, max(110, size.height))))
            panel.center()
        }
        return panel
    }

    func close(owner: String) {
        if owner == self.owner { window?.close() }
    }

    func windowWillClose(_ notification: Notification) {
        guard let closed = notification.object as? NSWindow, closed === window else { return }
        closed.delegate = nil
        window?.workspace?.workspaceDidClose()
        window = nil
        owner = nil
    }
}

final class EditorPanel: NSPanel {
    weak var workspace: (any WorkspaceModule)?
    override var canBecomeKey: Bool { true }

    // 菜单栏应用没有系统「编辑」菜单。只在此窗口内把编辑快捷键交给当前文本控件。
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if let workspace, attachedSheet == nil {
            if flags == .command && event.charactersIgnoringModifiers == "w" {
                performClose(nil)
                return true
            }
            if workspace.handleWorkspaceKey(event) { return true }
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
