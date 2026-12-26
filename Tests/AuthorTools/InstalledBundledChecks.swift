import AppKit
import MachO
import NotchBaseSDK
import SwiftUI

/// 同一组标准版模块，依次验证旧配置、独立安装、跨进程启停与恢复随附来源。
/// 对卡片只调用公开协议。测试目录外的用户偏好、文件和服务均不参与。
@main @MainActor
enum InstalledBundledChecks {
    static let old = ["quick-access", "file-shelf", "system-monitor", "calendar", "text-shelf", "focus-timer"]
    static let ids = old.map { "dev.notchbase." + $0 }
    static let pages = [2, 3, 1, 0, 3, 1]
    static let priorID = "org.example.counter"
    static let preset: [String: Data] = [
        "modules.options.quick-access": Data(#"{"pageSize":4,"showsFolder":false,"terminal":"iTerm"}"#.utf8),
        "modules.options.focus-timer": Data(#"{"focusSeconds":1,"restSeconds":75}"#.utf8),
        "modules.options.calendar": Data(#"{"mondayFirst":false,"showsTitles":false}"#.utf8),
        "modules.options.system-monitor": Data(#"{"interval":2000,"showsCores":false,"showsMemoryBreakdown":false}"#.utf8)
    ]

    static func prepare(_ root: URL) throws {
        let defaults = UserDefaults.standard
        // 由 2.9.0 宿主实际批准的旧包，连同原副本一起迁入。
        let payload = try Data(contentsOf: root.appending(path: "prefs.plist"))
        let prior = try PropertyListSerialization.propertyList(from: payload, format: nil) as! [String: Any]
        for (key, value) in prior { defaults.set(value, forKey: key) }
        defaults.set(old + [priorID], forKey: "modules.order")
        defaults.set([ExtraModules.quotaID], forKey: "modules.removed")
        defaults.set(Dictionary(uniqueKeysWithValues: (old + [priorID]).map { ($0, true) }), forKey: "modules.enabledOverrides")
        defaults.set(4, forKey: "pages.count")
        defaults.set(Dictionary(uniqueKeysWithValues: zip(old + [priorID], pages + [2])), forKey: "pages.assignments")
        defaults.set("system-monitor", forKey: "settings.leading")
        defaults.set("focus-timer", forKey: "settings.trailing")
        defaults.set(["calendar", priorID], forKey: "settings.mutedNotices")
        for (key, value) in preset { defaults.set(value, forKey: key) }
        let entries = [["id": UUID().uuidString, "url": root.appending(path: "Sample.txt").absoluteString]]
        defaults.set(try JSONEncoder().encode(entries), forKey: "modules.data.quick-access.entries")
    }

    static func loaded(_ info: PluginPackage.Info) -> Bool {
        (0..<_dyld_image_count()).contains { index in
            guard let path = _dyld_get_image_name(index) else { return false }
            return String(cString: path).hasSuffix("/" + info.sha256 + ".dylib")
        }
    }

    static func main() async throws {
        let root = URL(filePath: CommandLine.arguments[1], directoryHint: .isDirectory)
        let phase = CommandLine.arguments[2]
        precondition(URL.applicationSupportDirectory.path.hasPrefix(root.appending(path: "home").path + "/"))
        NSApplication.shared.setActivationPolicy(.prohibited)
        if phase == "install" { try prepare(root) }
        let defaults = UserDefaults.standard
        InitialLayout.prepare(in: defaults)
        let registry = ModuleRegistry()
        let settings = AppSettings()
        let layout = PageLayout()
        let library = ModuleLibrary(registry: registry, pluginDirectory: root.appending(path: "plugins"),
                                    safeMode: phase == "safe")
        let editor = ModuleEditor { id in
            (registry.enabledModules.first { $0.id == id } as? any ModuleWithTemporaryWork)?.editorCloseWarning
        }
        let queue = NoticeQueue()
        let runtime = ModuleRuntime(registry: registry, editor: editor, notices: queue) { _, _, _ in true }
        runtime.connect()
        let installed = library.plugins.installedIDs
        BuiltInModules.register(in: registry, installedPackages: installed)
        ExtraModules.register(in: registry, installedPackages: installed)
        library.restore()
        let prior = library.plugins.installed(priorID)!
        defer {
            registry.shutdown()
            precondition(defaults.synchronize())
        }

        func current(_ id: String) -> any NotchModule {
            guard let card = registry.modules.first(where: { $0.id == id }) else { fatalError("缺少 \(id)") }
            return card
        }
        func checkLayout() {
            precondition(registry.modules.map(\.id) == ids + [priorID], "顺序改变或加载了两份同名卡片")
            precondition(layout.pageCount == 4 && ids.map { layout.pageIndex(forModuleID: $0) } == pages)
            precondition(layout.pageIndex(forModuleID: priorID) == 2 && library.plugins.installed(priorID) == prior)
            precondition(settings.leading == ids[2] && settings.trailing == ids[5])
            precondition(!settings.allowsNotices(from: ids[3]) && !settings.allowsNotices(from: priorID))
            precondition(registry.removedBundles.map(\.id) == [ExtraModules.quotaID])
            for (key, value) in preset { precondition(defaults.data(forKey: key) == value, "偏好改变 \(key)") }
        }
        func checkCards(independent: Bool) {
            checkLayout()
            precondition(registry.isPlugin(current(priorID)) && loaded(prior.info))
            for id in ids {
                let card = current(id)
                precondition(registry.isEnabled(card) && registry.isPlugin(card) == independent)
                precondition(registry.isBundled(card) != independent)
                if independent { precondition(loaded(library.plugins.installed(id)!.info)) }
                registry.present([id], page: [id])
                let surface = NSHostingView(rootView: card.makeExpandedView().frame(width: 360))
                precondition(surface.fittingSize.height > 0, id)
                guard let configurable = card as? any ConfigurableModule else { fatalError(id) }
                let form = NSHostingView(rootView: configurable.makeSettingsView().frame(width: 400))
                precondition(form.fittingSize.height > 0, id)
                precondition(card.makeCompactLeadingView() != nil || card.makeCompactTrailingView() != nil)
                registry.present([])
            }
            let quick = (current(ids[0]) as! any ModuleActionProviding).moduleActions
            precondition(quick.contains { $0.id.hasPrefix("open-") && $0.title == "打开 Sample.txt" })
            let calendar = (current(ids[3]) as! any ModuleActionProviding).moduleActions
            precondition(calendar.contains { $0.id == "today" })
            precondition(runtime.perform(.init(moduleID: ids[3], actionID: "today")))
        }

        func preview(_ file: String) async throws {
            precondition(library.open([root.appending(path: file + ".notchplugin")]))
            let deadline = ContinuousClock.now + .seconds(10)
            while library.reading && .now < deadline { try await Task.sleep(for: .milliseconds(5)) }
            precondition(!library.reading)
        }
        func install(_ id: String, version: String) async throws {
            try await preview(id + "-" + version)
            guard let review = library.pluginReview else { fatalError(library.error ?? id) }
            precondition(review.receipt.info.id == id && !review.trusted && !library.confirm(review, in: layout))
            precondition(!loaded(review.receipt.info))
            review.placement = layout.rememberedPage(for: id)!
            review.trusted = true
            precondition(library.confirm(review, in: layout), library.error ?? id)
            precondition(library.plugins.installed(id)?.info.version == version && loaded(review.receipt.info))
        }

        checkLayout()
        switch phase {
        case "install":
            checkCards(independent: false)
            for id in ids {
                try await preview(id + "-1.0.0")
                precondition(library.pluginReview == nil && library.error?.contains("已随应用安装") == true)
                precondition(registry.remove(current(id)))
            }
            try InstalledShelfChecks.prepare(in: root)
            for id in ids.reversed() { try await install(id, version: "1.0.0") }
            checkCards(independent: true)
            try await InstalledShelfChecks.check(.installed, in: root, registry: registry, runtime: runtime, editor: editor)
            let timer = ids[5]
            precondition(runtime.perform(.init(moduleID: timer, actionID: "rest")))
            precondition((current(timer) as! any ModuleWithTemporaryWork).quitWarning != nil)
            precondition(runtime.perform(.init(moduleID: timer, actionID: "pause")))
            precondition(runtime.perform(.init(moduleID: timer, actionID: "reset")))
            precondition(runtime.perform(.init(moduleID: timer, actionID: "focus")))
            let deadline = ContinuousClock.now + .seconds(6)
            while queue.unreadCount == 0 && .now < deadline { try await Task.sleep(for: .milliseconds(20)) }
            precondition(queue.unreadCount == 1 && queue.recent.first?.item.source == timer)
            precondition((current(timer) as! any ModuleWithTemporaryWork).quitWarning == nil)
            try await install(timer, version: "1.0.1")
            checkCards(independent: true)
        case "safe":
            precondition(registry.enabledModules.isEmpty)
            for id in ids + [priorID] {
                precondition(current(id) is any DeferredModule && !loaded(library.plugins.installed(id)!.info))
            }
        case "reopen":
            checkCards(independent: true)
            try await InstalledAppChecks.launch(root: root, plugins: library.plugins, expected: ids + [priorID])
            precondition(library.plugins.installed(ids[5])?.info.version == "1.0.1")
            try await InstalledShelfChecks.check(.reopened, in: root, registry: registry, runtime: runtime, editor: editor)
            for id in ids { registry.setEnabled(false, for: current(id)) }
        case "enable":
            precondition(registry.enabledModules.map(\.id) == [priorID])
            for id in ids {
                precondition(current(id) is any DeferredModule && !loaded(library.plugins.installed(id)!.info))
                library.enablePlugin(current(id))
            }
            checkCards(independent: true)
            try await InstalledShelfChecks.check(.reenabled, in: root, registry: registry, runtime: runtime, editor: editor)
            for id in ids {
                library.removePlugin(current(id), from: layout)
                precondition(library.error == nil && library.plugins.installed(id) == nil)
            }
            try InstalledShelfChecks.checkRemoval(in: root)
            for id in ids.reversed() { precondition(registry.restore(id)) }
            checkCards(independent: false)
        case "restored":
            checkCards(independent: false)
            precondition(installed == [priorID])
            try await InstalledAppChecks.launch(root: root, plugins: library.plugins, expected: [priorID])
        default: fatalError(phase)
        }
        print("PASS SDK modules · \(phase) · 6 cards and pre-existing approval")
    }
}
