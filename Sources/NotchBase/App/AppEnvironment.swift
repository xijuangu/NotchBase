import AppKit
import SwiftUI

/// 创建应用服务，连接模块、面板与设置窗口。
@MainActor
final class AppEnvironment {
    private let settings = AppSettings()
    private let launchAtLogin = LaunchAtLogin()
    private let registry: ModuleRegistry
    private let pageLayout: PageLayout

    init() {
        InitialLayout.prepare(in: .standard)
        registry = ModuleRegistry()
        pageLayout = PageLayout()
        registry.didReleaseLegacySlot = { [settings, pageLayout] old, id in
            pageLayout.restoreSlot(old, as: id)
            settings.restoreSlot(old, as: id)
        }
    }
    private lazy var library = ModuleLibrary(
        registry: registry,
        safeMode: CommandLine.arguments.contains("--safe-mode") || NSEvent.modifierFlags.contains(.shift)
    )

    private lazy var coordinator = NotchCoordinator(settings: settings, registry: registry, pageLayout: pageLayout)

    private lazy var runtime = ModuleRuntime(registry: registry, editor: ModuleEditor(closeWarning: { [weak registry] id in
        (registry?.modules.first { $0.id == id } as? any ModuleWithTemporaryWork)?.editorCloseWarning
    }), notices: coordinator.noticeQueue, allowsNotices: { [settings] id in
        settings.compactNotices && settings.allowsNotices(from: id)
    }, settingsView: { [settings, weak registry] module, content in
        let notices = module.supportsCompactNotices ? settings.noticeSelection(for: module.id) : nil
        return AnyView(ModuleSettingsSheet(module: module, notices: notices, editorContent: content)
            .onDisappear {
                if let registry, registry.isEnabled(module) { registry.objectWillChange.send() }
            })
    }) { [weak self] id, duration, selected in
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
        library: library,
        pageLayout: pageLayout,
        session: coordinator.session,
        launchAtLogin: launchAtLogin,
        version: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "2.10.0",
        onPreview: { [weak self] page, module in self?.coordinator.togglePreview(page: page, moduleID: module) },
        onActions: { [weak self] in self?.statusItem.presentActions() },
        onQuit: { NSApp.terminate(nil) }
    )

    func start() {
        // 恢复时模块可能在首次启用回调里同步发送通知。
        runtime.connect()
        Self.registerModules(in: registry, plugins: library.plugins)
        library.restore()

        let statusItem = self.statusItem
        coordinator.contextMenuProvider = { [weak statusItem] in statusItem?.menu }
        coordinator.openSettingsHandler = { [weak self] in self?.showSettings() }

        statusItem.start()
        coordinator.start()
        coordinator.session.performAction = { [weak runtime] id, action in
            runtime?.perform(.init(moduleID: id, actionID: action)) ?? false
        }

        if library.plugins.safeMode || CommandLine.arguments.contains("--settings") { showSettings() }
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

    func openModules(_ urls: [URL]) {
        showSettings()
        guard !settingsWindow.hasSheet, !library.busy else {
            let alert = NSAlert()
            alert.messageText = "请先完成当前操作"
            alert.informativeText = "完成或取消当前操作后，请重新打开模块文件。"
            alert.runModal()
            return
        }
        library.open(urls)
    }

    private static func registerModules(in registry: ModuleRegistry, plugins: PluginStore) {
        let installed = plugins.installedIDs
        BuiltInModules.register(in: registry, installedPackages: installed)
        ExtraModules.register(in: registry, installedPackages: installed)
        #if NOTCHBASE_LOCAL
        LocalCardCatalog.register(in: registry)
        #endif
        if CommandLine.arguments.contains("--example-module") { registry.register(ExampleModule()) }
    }
}
