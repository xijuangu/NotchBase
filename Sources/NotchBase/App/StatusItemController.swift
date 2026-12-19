import AppKit
import Combine

/// 菜单栏图标和菜单。这个菜单同时用作刘海面板上的右键菜单。
@MainActor
final class StatusItemController: NSObject, NSMenuDelegate {
    private let coordinator: NotchCoordinator
    private let runtime: ModuleRuntime
    private let actionsItem = NSMenuItem(title: "快捷操作", action: nil, keyEquivalent: "")
    private let settings: AppSettings
    private let launchAtLogin: LaunchAtLogin
    private let onOpenSettings: () -> Void

    private var statusItem: NSStatusItem?
    private var cancellables: Set<AnyCancellable> = []

    private let toggleItem = NSMenuItem(title: "展开刘海面板", action: nil, keyEquivalent: "")
    private let launchItem = NSMenuItem(title: "登录时启动", action: nil, keyEquivalent: "")
    private let statusItemVisibilityItem = NSMenuItem(title: "显示菜单栏图标", action: nil, keyEquivalent: "")

    private(set) lazy var menu: NSMenu = {
        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false

        toggleItem.target = self
        toggleItem.action = #selector(togglePanel)

        let settingsItem = NSMenuItem(title: "设置…", action: #selector(openSettings), keyEquivalent: "")
        settingsItem.target = self

        launchItem.target = self
        launchItem.action = #selector(toggleLaunchAtLogin)

        statusItemVisibilityItem.target = self
        statusItemVisibilityItem.action = #selector(toggleStatusItemVisibility)

        let quitItem = NSMenuItem(title: "退出 NotchBase", action: #selector(quit), keyEquivalent: "")
        quitItem.target = self

        menu.addItem(toggleItem)
        menu.addItem(actionsItem)
        menu.addItem(settingsItem)
        menu.addItem(.separator())
        menu.addItem(launchItem)
        menu.addItem(statusItemVisibilityItem)
        menu.addItem(.separator())
        menu.addItem(quitItem)
        return menu
    }()

    init(
        coordinator: NotchCoordinator,
        runtime: ModuleRuntime,
        settings: AppSettings,
        launchAtLogin: LaunchAtLogin,
        onOpenSettings: @escaping () -> Void
    ) {
        self.coordinator = coordinator
        self.runtime = runtime
        self.settings = settings
        self.launchAtLogin = launchAtLogin
        self.onOpenSettings = onOpenSettings
    }

    func start() {
        settings.$showStatusItem
            .removeDuplicates()
            .sink { [weak self] isVisible in self?.setStatusItemVisible(isVisible) }
            .store(in: &cancellables)

        coordinator.$mode
            .sink { [weak self] _ in self?.syncMenuState() }
            .store(in: &cancellables)

        launchAtLogin.$isEnabled
            .sink { [weak self] _ in self?.syncMenuState() }
            .store(in: &cancellables)

        settings.$hoverMode
            .sink { [weak self] _ in self?.syncMenuState() }
            .store(in: &cancellables)

        syncMenuState()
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

    private func syncMenuState() {
        toggleItem.title = coordinator.mode == .expanded ? "收起刘海面板" : "展开刘海面板"
        launchItem.state = launchAtLogin.requiresApproval ? .mixed : (launchAtLogin.isEnabled ? .on : .off)
        launchItem.title = launchAtLogin.requiresApproval ? "允许登录时启动…" : "登录时启动"
        statusItemVisibilityItem.state = settings.showStatusItem ? .on : .off
        // 关闭悬停后保留菜单入口，方便手动展开面板。
        statusItemVisibilityItem.isEnabled = settings.hoverMode != .off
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

    /// 菜单打开前再同步一次状态：菜单可能是上次同步之后才弹出来的。
    nonisolated func menuNeedsUpdate(_ menu: NSMenu) {
        MainActor.assumeIsolated {
            syncMenuState()
            rebuildActions()
        }
    }

    private func rebuildActions() {
        let groups = runtime.groups
        actionsItem.isHidden = groups.isEmpty
        let commands = NSMenu()
        for group in groups {
            let module = NSMenuItem(title: group.title, action: nil, keyEquivalent: "")
            module.image = NSImage(systemSymbolName: group.icon, accessibilityDescription: nil)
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
        actionsItem.submenu = commands
    }

    @objc private func performAction(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? ModuleRuntime.ActionKey else { return }
        runtime.perform(key)
    }

    func presentActions() {
        rebuildActions()
        guard let commands = actionsItem.submenu, !commands.items.isEmpty else { return }
        commands.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }

    @objc private func togglePanel() {
        coordinator.toggle()
    }

    @objc private func openSettings() {
        onOpenSettings()
    }

    @objc private func toggleLaunchAtLogin() {
        if launchAtLogin.requiresApproval { launchAtLogin.openSettings() }
        else { launchAtLogin.setEnabled(!launchAtLogin.isEnabled) }
    }

    @objc private func toggleStatusItemVisibility() {
        guard settings.hoverMode != .off else { return }
        settings.showStatusItem.toggle()
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}
