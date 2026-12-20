import AppKit

/// 组合根：创建各个部件并把它们接起来。
/// 新增模块只需要在 `registerModules(in:)` 里登记。
@MainActor
final class AppEnvironment {
    private let settings = AppSettings()
    private let launchAtLogin = LaunchAtLogin()
    private let registry = ModuleRegistry()
    private let pageLayout = PageLayout()
    private lazy var sharedCards = SharedCardLibrary(registry: registry)

    private lazy var coordinator = NotchCoordinator(settings: settings, registry: registry, pageLayout: pageLayout)

    private lazy var runtime = ModuleRuntime(registry: registry, editor: ModuleEditor(closeWarning: { [weak registry] id in
        (registry?.modules.first { $0.id == id } as? any ModuleWithTemporaryWork)?.editorCloseWarning
    }, workspacePlacement: { [weak self] in
        guard let self else { return nil }
        let screens = NSScreen.screens
        let catalog = DisplayCatalog(displays: screens.map { DisplayInfo($0) })
        guard let index = catalog.resolve(settings.display, at: NSEvent.mouseLocation) else { return nil }
        let pinned = coordinator.prepareForWorkspace(on: screens[index])
        return WorkspacePlacement(screen: screens[index], pinned: pinned)
    }) { [weak registry] id in
        registry?.modules.first { $0.id == id } as? any WorkspaceModule
    }) {
        [weak self] id, duration, selected in
        self?.coordinator.reveal(moduleID: id, duration: duration, userSelected: selected) ?? false
    }

    private lazy var statusItem = StatusItemController(
        coordinator: coordinator,
        runtime: runtime,
        settings: settings,
        onOpenSettings: { [weak self] in self?.showSettings() }
    )

    private lazy var settingsWindow = SettingsWindowController(
        settings: settings,
        registry: registry,
        sharedCards: sharedCards,
        pageLayout: pageLayout,
        session: coordinator.session,
        launchAtLogin: launchAtLogin,
        version: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.7.0",
        onPreview: { [weak self] in self?.coordinator.togglePreview() },
        onPreviewPage: { [weak self] page in
            self?.coordinator.showPinned()
            self?.pageLayout.setCurrentPage(page)
        },
        onActions: { [weak self] in self?.statusItem.presentActions() },
        onQuit: { NSApp.terminate(nil) }
    )

    func start() {
        Self.registerModules(in: registry)
        sharedCards.restore()

        let statusItem = self.statusItem
        coordinator.contextMenuProvider = { [weak statusItem] in statusItem?.menu }
        coordinator.openSettingsHandler = { [weak self] in self?.showSettings() }

        statusItem.start()
        coordinator.start()
        runtime.connect()
        coordinator.session.performAction = { [weak runtime] id, action in
            runtime?.perform(.init(moduleID: id, actionID: action)) ?? false
        }

        if CommandLine.arguments.contains("--settings") { showSettings() }
        switch LaunchArguments().showPanel {
        case .compact: coordinator.showPinned(.compact)
        case .expanded: coordinator.showPinned(.expanded)
        case nil: break
        }
    }

    var quitWarnings: [String] {
        registry.enabledModules.compactMap { ($0 as? any ModuleWithTemporaryWork)?.quitWarning }
    }

    func stop() {
        coordinator.stop()
        registry.shutdown()
    }

    func refreshLoginStatus() { launchAtLogin.refresh() }

    func showSettings() {
        launchAtLogin.refresh()
        settingsWindow.show()
    }

    func openSharedCards(_ urls: [URL]) {
        showSettings()
        guard !settingsWindow.hasSheet, !sharedCards.reading, sharedCards.review == nil else {
            let alert = NSAlert()
            alert.messageText = "未打开新文件"
            alert.informativeText = "请先完成或取消当前操作，再重新打开要导入的模块。"
            alert.runModal()
            return
        }
        sharedCards.open(urls)
    }

    private static func registerModules(in registry: ModuleRegistry) {
        BuiltInModules.register(in: registry)
        ExtraModules.register(in: registry)
        #if NOTCHBASE_LOCAL
        LocalCardCatalog.register(in: registry)
        #endif
        if CommandLine.arguments.contains("--example-module") { registry.register(ExampleModule()) }
    }
}
