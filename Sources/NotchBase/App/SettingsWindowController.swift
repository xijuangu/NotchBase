import AppKit
import SwiftUI

/// 设置窗口。应用是菜单栏应用，没有主菜单，所以用 `⌘,` 之外的方式（菜单栏图标、刘海右键）打开。
@MainActor
final class SettingsWindowController {
    private let rootView: SettingsView
    private var window: NSWindow?

    init(
        settings: AppSettings,
        registry: ModuleRegistry,
        sharedCards: SharedCardLibrary,
        pageLayout: PageLayout,
        session: PanelSession,
        launchAtLogin: LaunchAtLogin,
        version: String,
        onPreview: @escaping () -> Void,
        onPreviewPage: @escaping (Int) -> Void,
        onActions: @escaping () -> Void,
        onQuit: @escaping () -> Void
    ) {
        self.rootView = SettingsView(
            settings: settings,
            registry: registry,
            sharedCards: sharedCards,
            pageLayout: pageLayout,
            session: session,
            launchAtLogin: launchAtLogin,
            version: version,
            onPreview: onPreview,
            onPreviewPage: onPreviewPage,
            onActions: onActions,
            onQuit: onQuit
        )
    }

    var hasSheet: Bool { window?.attachedSheet != nil }

    func show() {
        if window == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: rootView))
            window.title = "NotchBase 设置"
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.isMovableByWindowBackground = true
            window.isReleasedWhenClosed = false
            // 给侧边栏和控件留足宽度，在小屏上允许主列滚动。
            window.contentMinSize = NSSize(width: 690, height: 490)
            window.setContentSize(NSSize(width: 760, height: 610))
            window.center()
            window.setFrameAutosaveName("NotchBase.Preferences")
            self.window = window
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }
}
