import AppKit

/// 组合根：创建各个部件并把它们接起来。
/// 新增模块只需要在 `registerModules(in:)` 里登记。
@MainActor
final class AppEnvironment {
    private let settings = AppSettings()
    private let launchAtLogin = LaunchAtLogin()
    private let registry = ModuleRegistry()
    private let pageLayout = PageLayout()

    private lazy var coordinator = NotchCoordinator(settings: settings, registry: registry, pageLayout: pageLayout)

    private lazy var runtime = ModuleRuntime(registry: registry, editor: ModuleEditor()) {
        [weak self] id, duration, selected in
        self?.coordinator.reveal(moduleID: id, duration: duration, userSelected: selected) ?? false
    }

    private lazy var statusItem = StatusItemController(
        coordinator: coordinator,
        runtime: runtime,
        settings: settings,
        launchAtLogin: launchAtLogin,
        onOpenSettings: { [weak self] in self?.showSettings() }
    )

    private lazy var settingsWindow = SettingsWindowController(
        settings: settings,
        registry: registry,
        pageLayout: pageLayout,
        session: coordinator.session,
        launchAtLogin: launchAtLogin,
        version: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0.0",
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

        let statusItem = self.statusItem
        coordinator.contextMenuProvider = { [weak statusItem] in statusItem?.menu }
        coordinator.openSettingsHandler = { [weak self] in self?.showSettings() }

        statusItem.start()
        coordinator.start()
        runtime.connect()

        if CommandLine.arguments.contains("--settings") { showSettings() }
        switch LaunchArguments().showPanel {
        case .compact: coordinator.showPinned(.compact)
        case .expanded: coordinator.showPinned(.expanded)
        case nil: break
        }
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

    private static func registerModules(in registry: ModuleRegistry) {
        BuiltInModules.register(in: registry)
        #if NOTCHBASE_LOCAL
        LocalModules.register(in: registry)
        #endif
        if CommandLine.arguments.contains("--example-module") { registry.register(ExampleModule()) }
    }
}
