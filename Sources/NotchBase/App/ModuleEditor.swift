import AppKit
import SwiftUI

/// 只在创建下拉工作区时定位。按物理屏幕中线对齐，在侧边 Dock 和异形安全区内修正。
struct WorkspacePlacement {
    let screenFrame: NSRect
    let visibleFrame: NSRect
    let safeTop: CGFloat
    let pinned: Bool

    func frame(for size: NSSize) -> NSRect? {
        let visible = screenFrame.intersection(visibleFrame)
        guard !visible.isEmpty else { return nil }
        // 已固定的刘海面板最多占据上半屏，不能因打开工作区而清除图钉。
        let top = min(visible.maxY, screenFrame.maxY - max(0, safeTop),
                      pinned ? screenFrame.midY : screenFrame.maxY)
        let inset = min(16, floor(visible.width / 12), floor((top - visible.minY) / 8))
        guard inset >= 0 else { return nil }
        let width = min(size.width, visible.width - inset * 2)
        let height = min(size.height, top - visible.minY - inset * 2)
        guard width > 0, height > 0 else { return nil }
        let x = min(max(floor(screenFrame.midX - width / 2), visible.minX + inset), visible.maxX - width - inset)
        return NSRect(x: x, y: top - inset - height, width: width, height: height)
    }
}

extension WorkspacePlacement {
    @MainActor init(screen: NSScreen, pinned: Bool) {
        self.init(screenFrame: screen.frame, visibleFrame: screen.visibleFrame,
                  safeTop: screen.safeAreaInsets.top, pinned: pinned)
    }
}

/// 与刘海窗口分离。仅响应用户主动选择的操作，避免普通悬停、翻页和投放抢走焦点。
@MainActor
final class ModuleEditor: NSObject, ModuleEditorPresenting, NSWindowDelegate {
    private var owner: String?
    private var window: EditorPanel?
    private let closeWarning: (String) -> String?
    private let workspaceForID: (String) -> (any WorkspaceModule)?
    private let workspacePlacement: () -> WorkspacePlacement?
    private var closing: Task<Void, Never>?
    private weak var previousResponder: NSResponder?

    init(closeWarning: @escaping (String) -> String? = { _ in nil }, workspacePlacement: @escaping () -> WorkspacePlacement? = {
        NSScreen.main.map { WorkspacePlacement(screen: $0, pinned: false) }
    }, workspaceForID: @escaping (String) -> (any WorkspaceModule)? = { _ in nil }) {
        self.closeWarning = closeWarning
        self.workspacePlacement = workspacePlacement
        self.workspaceForID = workspaceForID
    }

    func open(owner: String, title: String, content: AnyView) -> Bool {
        if let window {
            guard self.owner == owner else { return false }
            if closing != nil {
                closing?.cancel()
                closing = nil
                window.ignoresMouseEvents = false
                if let previousResponder { window.makeFirstResponder(previousResponder) }
                previousResponder = nil
                window.transition(opening: true)
            }
            NSApp.activate()
            window.makeKeyAndOrderFront(nil)
            return false
        }
        let panel = makePanel(title: title, content: content, workspace: workspaceForID(owner))
        self.owner = owner
        window = panel
        if panel.dropsFromTop {
            NotificationCenter.default.addObserver(self, selector: #selector(deactivated(_:)),
                name: NSApplication.didResignActiveNotification, object: nil)
            panel.alphaValue = 0
        }
        NSApp.activate()
        panel.makeKeyAndOrderFront(nil)
        if panel.dropsFromTop { panel.transition(opening: true) }
        return true
    }

    /// 分开配置普通表单和占满窗口的工作区，避免让非交互面板取得焦点。
    func makePanel(title: String, content: AnyView, workspace: (any WorkspaceModule)?) -> EditorPanel {
        let root = workspace == nil
            ? AnyView(content.padding(20).frame(minWidth: 320)
                .onExitCommand { [weak self] in self?.window?.performClose(nil) })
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
            panel.styleMask.insert(.fullSizeContentView)
            panel.titleVisibility = .hidden
            panel.titlebarAppearsTransparent = true
            panel.titlebarSeparatorStyle = .none
            panel.tabbingMode = .disallowed
            if workspace.workspaceDropsFromTop, let frame = workspacePlacement()?.frame(for: workspace.workspaceInitialSize) {
                panel.dropsFromTop = true
                panel.hidesOnDeactivate = true
                panel.isFloatingPanel = false
                panel.level = .normal
                panel.collectionBehavior = [.fullScreenNone]
                panel.animationBehavior = .none
                let minimum = workspace.workspaceMinimumSize
                panel.contentMinSize = NSSize(width: min(frame.width, minimum.width), height: min(frame.height, minimum.height))
                panel.setFrame(frame, display: false)
            } else {
                panel.styleMask.insert(.miniaturizable)
                panel.contentMinSize = workspace.workspaceMinimumSize
                panel.setContentSize(workspace.workspaceInitialSize)
                panel.center()
                panel.setFrameAutosaveName("NotchBase.Workspace." + workspace.id)
            }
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

    /// 失活和停用模块时直接释放。只为主动点关闭或 ⌘W 播放退场动画。
    @objc private func deactivated(_ notification: Notification) {
        if window?.dropsFromTop == true { window?.close() }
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
        guard window.dropsFromTop else { return true }
        guard closing == nil else { return false }
        // 退场期间不要继续把新输入交给终端。若同一窗口立即重开，恢复原响应者。
        previousResponder = window.firstResponder
        window.makeFirstResponder(nil)
        window.ignoresMouseEvents = true
        let duration = window.transition(opening: false)
        // 窗口被遮挡时 AppKit 的动画完成回调可能不会触发，按同一时长收尾。
        closing = Task { [weak window] in
            try? await Task.sleep(for: .seconds(duration))
            if !Task.isCancelled { window?.close() }
        }
        return false
    }

    func windowWillClose(_ notification: Notification) {
        guard let closed = notification.object as? NSWindow, closed === window else { return }
        closed.delegate = nil
        closing?.cancel()
        closing = nil
        previousResponder = nil
        let workspace = window?.workspace
        if window?.dropsFromTop == true {
            NotificationCenter.default.removeObserver(self, name: NSApplication.didResignActiveNotification, object: nil)
            closed.contentViewController = nil
            closed.contentView = nil
        }
        window = nil
        owner = nil
        workspace?.workspaceDidClose()
    }
}

final class EditorPanel: NSPanel {
    weak var workspace: (any WorkspaceModule)?
    fileprivate var dropsFromTop = false
    override var canBecomeKey: Bool { true }

    /// 窗口和 PTY 从第一帧起都使用最终尺寸，只移动内容层，不连续调整终端列数。
    @discardableResult
    fileprivate func transition(opening: Bool) -> TimeInterval {
        let motion = IslandMotion.current
        let duration = motion.reduced ? motion.feedbackDuration : (opening ? 0.20 : 0.14)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = duration
            context.timingFunction = CAMediaTimingFunction(name: opening ? .easeOut : .easeIn)
            animator().alphaValue = opening ? 1 : 0
        }
        if let contentView {
            contentView.wantsLayer = true
            contentView.layer?.removeAnimation(forKey: "workspace.slide")
            if !motion.reduced {
                let slide = CABasicAnimation(keyPath: "transform.translation.y")
                let offset: CGFloat = contentView.isFlipped ? -18 : 18
                slide.fromValue = opening ? offset : 0
                slide.toValue = opening ? 0 : offset
                slide.duration = duration
                slide.timingFunction = CAMediaTimingFunction(name: opening ? .easeOut : .easeIn)
                contentView.layer?.add(slide, forKey: "workspace.slide")
            }
        }
        return duration
    }

    // 菜单栏应用没有系统「编辑」菜单。只在此窗口内把编辑快捷键交给当前文本控件。
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if dropsFromTop && (!isKeyWindow || ignoresMouseEvents) { return false }
        if attachedSheet == nil {
            if flags == .command && event.charactersIgnoringModifiers == "w" {
                performClose(nil)
                return true
            }
            if workspace?.handleWorkspaceKey(event) == true { return true }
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
