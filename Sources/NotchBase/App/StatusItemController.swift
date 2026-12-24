import AppKit
import Combine

/// 菜单栏图标和菜单。这个菜单同时用作刘海面板上的右键菜单。
@MainActor
final class StatusItemController: NSObject, NSMenuDelegate {
    private let coordinator: NotchCoordinator
    private let runtime: ModuleRuntime
    private let settings: AppSettings
    private let onOpenSettings: () -> Void

    private var statusItem: NSStatusItem?
    private var cancellables: Set<AnyCancellable> = []

    private(set) lazy var menu: NSMenu = {
        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false
        rebuild(menu)
        return menu
    }()

    init(
        coordinator: NotchCoordinator,
        runtime: ModuleRuntime,
        settings: AppSettings,
        onOpenSettings: @escaping () -> Void
    ) {
        self.coordinator = coordinator
        self.runtime = runtime
        self.settings = settings
        self.onOpenSettings = onOpenSettings
    }

    func start() {
        settings.$showStatusItem
            .removeDuplicates()
            .sink { [weak self] isVisible in self?.setStatusItemVisible(isVisible) }
            .store(in: &cancellables)
    }

    private func setStatusItemVisible(_ isVisible: Bool) {
        if isVisible {
            guard statusItem == nil else { return }
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            item.button?.image = Self.makeStatusImage()
            item.button?.toolTip = "NotchBase"
            item.button?.setAccessibilityLabel("NotchBase")
            item.menu = menu
            statusItem = item
            Log.debug("status item created, button=\(item.button != nil) image=\(String(describing: item.button?.image?.size))")
        } else if let item = statusItem {
            NSStatusBar.system.removeStatusItem(item)
            statusItem = nil
        }
    }

    /// 菜单栏图标：一块屏幕，顶部中间被刘海咬掉一块。
    private static func makeStatusImage() -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            let screen = NSBezierPath(
                roundedRect: NSRect(x: 1.75, y: 3.75, width: 14.5, height: 10),
                xRadius: 2.75,
                yRadius: 2.75
            )
            screen.lineWidth = 1.5
            screen.stroke()

            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current?.compositingOperation = .clear
            NSBezierPath(
                roundedRect: NSRect(x: 6.25, y: 12.25, width: 5.5, height: 3),
                xRadius: 1.25,
                yRadius: 1.25
            ).fill()
            NSGraphicsContext.restoreGraphicsState()
            return true
        }
        image.isTemplate = true
        return image
    }

    // 打开时取当前模块及动作，避免菜单在后台持续订阅。
    nonisolated func menuNeedsUpdate(_ menu: NSMenu) {
        MainActor.assumeIsolated { rebuild(self.menu) }
    }

    private func rebuild(_ menu: NSMenu) {
        menu.removeAllItems()
        let title = coordinator.mode == .expanded ? "收起面板" : "展开面板"
        menu.addItem(withTitle: title, action: #selector(togglePanel), keyEquivalent: "").target = self
        menu.addItem(.separator())
        appendActions(to: menu)
        if menu.items.count > 2 { menu.addItem(.separator()) }
        menu.addItem(withTitle: "设置…", action: #selector(openSettings), keyEquivalent: "").target = self
        menu.addItem(withTitle: "退出 NotchBase", action: #selector(quit), keyEquivalent: "").target = self
    }

    private func appendActions(to commands: NSMenu) {
        if let notice = coordinator.noticeMenuEntry {
            let item = NSMenuItem(title: "查看通知 · " + notice.title, action: #selector(openNotice(_:)), keyEquivalent: "")
            item.image = NSImage(systemSymbolName: "bell", accessibilityDescription: nil)
            item.target = self
            item.representedObject = notice.id
            commands.addItem(item)
        }
        for group in runtime.groups {
            let module = NSMenuItem(title: group.title, action: nil, keyEquivalent: "")
            module.image = NSImage(systemSymbolName: group.icon, accessibilityDescription: nil)
            if group.entries.count == 1 {
                module.action = #selector(performAction(_:))
                module.target = self
                module.representedObject = group.entries[0].key
                commands.addItem(module)
                continue
            }
            let submenu = NSMenu()
            for (index, entry) in group.entries.enumerated() {
                if index == 1 { submenu.addItem(.separator()) }
                let item = NSMenuItem(title: entry.title, action: #selector(performAction(_:)), keyEquivalent: "")
                item.image = NSImage(systemSymbolName: entry.icon, accessibilityDescription: nil)
                item.target = self
                item.representedObject = entry.key
                submenu.addItem(item)
            }
            module.submenu = submenu
            commands.addItem(module)
        }
    }

    @objc private func performAction(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? ModuleRuntime.ActionKey else { return }
        runtime.perform(key)
    }

    @objc private func openNotice(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        // 等原生菜单退出跟踪，仍只打开用户选中的这一条。
        Task { @MainActor [weak self] in self?.coordinator.openNotice(id) }
    }

    func presentActions() {
        let commands = NSMenu()
        appendActions(to: commands)
        guard !commands.items.isEmpty else { return }
        commands.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }

    @objc private func togglePanel() {
        coordinator.toggle()
    }

    @objc private func openSettings() {
        onOpenSettings()
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}
