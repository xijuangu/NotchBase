import SwiftUI

/// 挂载真实设置工作表，直接改变该次预览绑定的选择。全程保留用户的窗口焦点。
@MainActor
enum PluginReviewChecks {
    private final class Counter: ModuleActionProviding {
        var moduleActions: [ModuleAction] { [.init(id: "add", title: "加一", icon: "plus") {}] }
        let id = "org.example.counter"
        let title = "随手计数"
        let icon = "plus.circle"
        func makeExpandedView() -> AnyView { AnyView(Text("0")) }
    }

    static func run() async throws {
        let suite = "dev.notchbase.review-check." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        let folder = URL.temporaryDirectory.appending(path: suite, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: folder)
        }
        var creations = 0
        let registry = ModuleRegistry(defaults: defaults)
        let library = ModuleLibrary(registry: registry, defaults: defaults, pluginDirectory: folder.appending(path: "Plugins"),
                                    backend: .init(verify: { _ in }, load: { url in
                                        creations += 1
                                        if try Data(contentsOf: url) == Data("2.0.0".utf8) { throw PluginIssue("测试用加载失败") }
                                        return Counter()
                                    }))
        let layout = PageLayout(defaults: defaults)
        layout.setPageCount(3)
        layout.setCurrentPage(1)
        let content = SettingsView(settings: AppSettings(defaults: defaults), registry: registry, library: library,
                                   pageLayout: layout, session: PanelSession(), launchAtLogin: LaunchAtLogin(),
                                   version: "test", onPreview: { _, _ in }, onActions: {}, onQuit: {})
        let window = NSWindow(contentViewController: NSHostingController(rootView: content))
        window.setContentSize(NSSize(width: 738, height: 524))
        window.appearance = NSAppearance(named: .aqua)
        window.alphaValue = 0
        window.orderBack(nil)
        defer { window.orderOut(nil) }
        let sample = folder.appending(path: "Counter.notchplugin")
        let id = "org.example.counter"
        func preview(_ version: String) async throws -> NSWindow {
            let bytes = Data(version.utf8)
            let info: [String:Any] = [
                "format": 2, "minimumHostVersion": "2.5.0", "capabilities": ["actions"],
                "platform": "macos-arm64", "id": id, "title": "随手计数",
                "author": "NotchBase", "version": version, "summary": "点击计数，在模块设置里调整步长",
                "payload": bytes.base64EncodedString(), "sha256": PluginPackage.digest(bytes)
            ]
            try JSONSerialization.data(withJSONObject: info, options: [.sortedKeys]).write(to: sample)
            precondition(library.open([sample]))
            try await wait { window.attachedSheet != nil }
            try await Task.sleep(for: .milliseconds(320))
            guard let sheet = window.attachedSheet, library.pluginReview?.receipt.info.version == version else {
                throw PluginIssue("未打开测试模块预览")
            }
            return sheet
        }

        try await Task.sleep(for: .milliseconds(180))
        func accept() async throws {
            guard let request = library.pluginReview, !request.trusted, !library.confirm(request, in: layout) else {
                throw PluginIssue("预览应要求重新确认来源")
            }
            if request.prior == nil { precondition(request.placement == 1) }
            request.trusted = true
            try await Task.sleep(for: .milliseconds(220))
            precondition(library.confirm(request, in: layout))
        }

        let first = try await preview("1.0.0")
        precondition(creations == 0)
        precondition(library.pluginReview?.receipt.info.featureNames == ["快捷操作"])
        try capture(first, name: "plugin-preview")
        try await accept()
        try await wait { window.attachedSheet == nil && registry.enabledIDs.contains(id) }
        precondition(creations == 1 && layout.pageIndex(forModuleID: id) == 1)
        registry.setEnabled(false, for: registry.modules[0])
        try await Task.sleep(for: .milliseconds(300))
        let next = try await preview("1.1.0")
        try capture(next, name: "plugin-update")
        try await accept()
        try await wait { window.attachedSheet == nil && library.plugins.installed(id)?.info.version == "1.1.0" }
        precondition(creations == 1 && registry.enabledIDs.isEmpty && layout.pageIndex(forModuleID: id) == 1)
        library.enablePlugin(registry.modules[0])
        precondition(creations == 2 && registry.enabledIDs.contains(id))
        library.showPlugin(id)
        try await wait { window.attachedSheet != nil }
        try await Task.sleep(for: .milliseconds(320))
        guard let details = window.attachedSheet, let report = library.pluginReview?.diagnosticText,
              report.contains("最近一次正常加载  1.1.0") else {
            throw PluginIssue("缺少已安装版本的诊断")
        }
        try capture(details, name: "plugin-diagnostic")
        library.pluginReview = nil
        try await wait { window.attachedSheet == nil }
        // 停用时接收错误的更新，同时模拟上次可用副本被清理。重新选择原件后再次确认。
        let previous = library.plugins.installed(id)!
        registry.setEnabled(false, for: registry.modules[0])
        _ = try await preview("2.0.0")
        try await accept()
        try await wait { window.attachedSheet == nil }
        try FileManager.default.removeItem(at: folder.appending(path: "Plugins/" + previous.fileHash + ".notchplugin"))
        do {
            try library.plugins.enable(registry.modules[0])
            preconditionFailure("加载异常后需要用户重选原件")
        } catch {
            precondition(error.localizedDescription.contains("原版安装文件"))
        }
        let recovery = try await preview("1.1.0")
        precondition(library.pluginReview?.restoresOriginal == true)
        try capture(recovery, name: "plugin-recovery")
        try await accept()
        try await wait { window.attachedSheet == nil }
        precondition(creations == 3 && registry.enabledIDs.isEmpty && layout.pageIndex(forModuleID: id) == 1)
        library.enablePlugin(registry.modules[0])
        precondition(creations == 4 && registry.enabledIDs.contains(id))
        library.removePlugin(registry.modules[0], from: layout)
        precondition(registry.modules.isEmpty)
        let failureSheet = try await preview("2.0.0")
        guard let failed = library.pluginReview else { throw PluginIssue("未打开待测工作表") }
        failed.trusted = true
        precondition(!library.confirm(failed, in: layout))
        try await Task.sleep(for: .milliseconds(320))
        guard window.attachedSheet === failureSheet, library.pluginReview === failed, !failed.trusted,
              let text = failed.diagnosticText, text.contains("加载模块"), text.contains("未安装"),
              !text.contains("测试用加载失败"), library.plugins.installed(id) == nil,
              registry.modules.isEmpty else { throw PluginIssue("应只保留本次失败诊断") }
        try capture(failureSheet, name: "plugin-failure")
        library.pluginReview = nil
        try await wait { window.attachedSheet == nil }
        print("安装窗口通过 · 信任默认关闭、确认后安装、跟随当前页面、停用更新重新确认、按需启用、重选原件恢复、已安装模块与首次失败诊断")
    }

    private static func wait(for condition: () -> Bool) async throws {
        let end = ContinuousClock.now + .seconds(5)
        while !condition() {
            if .now > end { throw PluginIssue("等待模块预览超时") }
            try await Task.sleep(for: .milliseconds(25))
        }
    }

    private static func capture(_ sheet: NSWindow, name: String) throws {
        guard let view = sheet.contentView, view.bounds.width >= 400, view.bounds.height >= 250,
              view.bounds.height < 640, let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
            throw PluginIssue("模块预览尺寸异常")
        }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let root = URL(fileURLWithPath: "build/checks/screens", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try bitmap.representation(using: .png, properties: [:])!.write(to: root.appending(path: name + ".png"))
    }
}
