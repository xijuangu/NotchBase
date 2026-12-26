import Foundation
import MachO
import SwiftUI
#if WITH_NOTICES
import NotchBaseSDK
#endif

/// 模拟偏好域，每个进程只读写测试目录中的 plist。安装记录和模块副本走正式路径。
private final class IsolatedDefaults: UserDefaults {
    var values: [String: Any] = [:]
    override func dictionary(forKey key: String) -> [String: Any]? { values[key] as? [String: Any] }
    override func stringArray(forKey key: String) -> [String]? { values[key] as? [String] }
    override func bool(forKey key: String) -> Bool { values[key] as? Bool ?? false }
    override func integer(forKey key: String) -> Int { values[key] as? Int ?? 0 }
    override func set(_ value: Any?, forKey key: String) { values[key] = value }
    override func set(_ value: Int, forKey key: String) { values[key] = value }
    override func set(_ value: Bool, forKey key: String) { values[key] = value }
    override func removeObject(forKey key: String) { values.removeValue(forKey: key) }
}

@main @MainActor
enum PluginInstallChecks {
    private static func loaded(_ info: PluginPackage.Info) -> Bool {
        (0..<_dyld_image_count()).contains { index in
            guard let path = _dyld_get_image_name(index) else { return false }
            return String(cString: path).hasSuffix("/" + info.sha256 + ".dylib")
        }
    }

    static func main() async throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let phase = CommandLine.arguments[2]
        let id = "org.example.counter"
        let saved = root.appendingPathComponent("prefs.plist")
        let archive = root.appendingPathComponent("plugins")
        let defaults = IsolatedDefaults()
        if !["first", "examples-first", "baseline", "quota-import", "draft-install", "draft-baseline"].contains(phase) {
            let payload = try Data(contentsOf: saved)
            defaults.values = try PropertyListSerialization.propertyList(from: payload, format: nil) as! [String: Any]
        }
        let registry = ModuleRegistry(defaults: defaults)
        let layout = PageLayout(defaults: defaults)
        let library = ModuleLibrary(registry: registry, defaults: defaults, pluginDirectory: archive, safeMode: phase == "safe")
        #if WITH_NOTICES
        let quota = "dev.notchbase.ai-quota"
        #if !QUOTA_BASELINE
        if phase == "quota-upgrade" {
            precondition(library.plugins.installed(quota) != nil)
            registry.bundle(quota, "AI 额度", package: .installed) { fatalError("duplicate bundled module") }
        }
        #endif
        #endif
        library.restore()

        func install(_ file: String, _ page: Int = 0) async throws {
            let url = root.appendingPathComponent(file + ".notchplugin")
            precondition(library.open([url]))
            let until = ContinuousClock.now + .seconds(10)
            while library.reading && .now < until { try await Task.sleep(for: .milliseconds(5)) }
            guard let review = library.pluginReview else { fatalError(library.error ?? "缺少安装预览") }
            precondition(!loaded(review.receipt.info))
            precondition(!review.trusted && !library.confirm(review))
            precondition(!loaded(review.receipt.info))
            review.trusted = true
            review.placement = page
            precondition(library.confirm(review, in: layout), library.error ?? "安装未成功")
            precondition(loaded(review.receipt.info))
        }

        func active(_ step: Int) {
            precondition(registry.enabledModules.count == 1)
            let module = registry.enabledModules[0]
            precondition(module.id == id && registry.isPlugin(module))
            let actions = module as! any ModuleActionProviding
            precondition(actions.moduleActions[0].title.hasSuffix("+\(step)"))
            actions.moduleActions[0].action()
            precondition(actions.moduleActions.last?.title == "清零（当前 \(step)）")
            _ = (module as! any ConfigurableModule).makeSettingsView()
            _ = module.makeExpandedView()
        }

        switch phase {
        #if PREVIOUS_HOST
        case "draft-baseline":
            // 2.9.0 必须在预览和执行前拦截新版包，并保留当前审批与页面。
            layout.setPageCount(3)
            try await install("Counter", 2)
            let counter = registry.enabledModules[0]
            let receipt = library.plugins.installed(id)
            registry.setEnabled(false, for: counter)
            let file = root.appending(path: "org.example.draft-1.0.0.notchplugin")
            let draft = try JSONDecoder().decode(PluginPackage.Info.self, from: Data(contentsOf: file))
            precondition(!loaded(draft) && library.open([file]))
            let deadline = ContinuousClock.now + .seconds(10)
            while library.reading && .now < deadline { try await Task.sleep(for: .milliseconds(5)) }
            precondition(!library.reading && library.pluginReview == nil && library.error?.contains("2.10.0") == true)
            precondition(!loaded(draft) && library.plugins.installed(draft.id) == nil)
            precondition(receipt != nil && library.plugins.installed(id) == receipt && registry.enabledModules.isEmpty)
            precondition(registry.modules.count == 1 && layout.pageIndex(forModuleID: id) == 2)
            library.enablePlugin(counter)
            active(1)
        #endif
        #if WITH_MODULE_LIFECYCLE
        case "draft-install", "draft-restore", "draft-disabled":
            let deferred = phase == "draft-disabled" ? library.plugins.installed("org.example.draft")?.info : nil
            try await InstalledDraftChecks.run(phase: phase, root: root, registry: registry,
                                                library: library, layout: layout, install: install)
            if let deferred { precondition(!loaded(deferred), "移除停用模块不应加载代码") }
        #endif
        #if WITH_NOTICES
        case "quota-import", "quota-upgrade":
            if phase == "quota-import" {
                layout.setPageCount(2)
                try await install("AIQuota", 1)
            }
            precondition(registry.modules.count == 1 && registry.enabledModules.count == 1)
            let module = registry.modules[0]
            precondition(module.id == quota && registry.isPlugin(module) && module.title == "AI 额度")
            precondition(layout.pageIndex(forModuleID: quota) == 1 && registry.removedBundles.isEmpty)
            precondition(module is any CompactNoticeProviding && module is any ModuleLayoutProviding)
            _ = module.makeExpandedView()
            _ = (module as! any ConfigurableModule).makeSettingsView()
            if phase == "quota-upgrade" {
                library.removePlugin(module, from: layout)
                precondition(registry.modules.isEmpty && registry.removedBundles.first?.id == quota)
                #if WITH_MODULE_LIFECYCLE
                precondition(layout.pageIndex(forModuleID: quota) == 1, "切换来源应保留已选页面")
                #endif
            }
        #endif
        case "examples-first", "examples-update", "examples-reopen":
            try await InstalledExampleChecks.run(phase: phase, registry: registry, layout: layout, install: install)
        case "baseline":
            // C01 starts here with the frozen SDK and host. Author settings use
            // .standard in the unique host domain, independently of install receipts.
            layout.setPageCount(3)
            try await install("Counter", 2)
            active(1)
            ModuleSettingsStore(id, initial: 1, defaults: .standard).save(10)
            precondition(UserDefaults.standard.synchronize())

            // C03 exercises the old loader's actual failure, after consent.
            let file = root.appendingPathComponent("FocusLab.notchplugin")
            let timer = try PluginPackage.read(file)
            let review = try library.plugins.inspect(timer, filename: file.lastPathComponent)
            precondition(!review.trusted && !loaded(timer.info))
            review.trusted = true
            do {
                try library.plugins.install(review)
                fatalError("旧版宿主意外安装了依赖新版界面组件的示例")
            } catch {
                print("C03 · 2.2.2 · \(error.localizedDescription)")
            }
            precondition(library.plugins.installed(timer.info.id) == nil && registry.modules.count == 1)
            precondition(registry.isEnabled(registry.modules[0]) && layout.pageIndex(forModuleID: id) == 2)
            registry.setEnabled(false, for: registry.modules[0])
        case "candidate":
            let expected = try PluginPackage.read(root.appendingPathComponent("Counter.notchplugin"))
            precondition(library.plugins.installed(id)?.fileHash == expected.fileHash)
            precondition(registry.enabledModules.isEmpty && !loaded(expected.info))
            precondition(layout.pageIndex(forModuleID: id) == 2 && registry.modules.count == 1)
            library.enablePlugin(registry.modules[0])
            precondition(loaded(expected.info))
            active(10)
            library.removePlugin(registry.modules[0], from: layout)
            precondition(registry.modules.isEmpty)
            print("PASS C01 · 2.2.2 receipt, page three, disabled state, module setting and action")
        case "first":
            precondition(registry.modules.isEmpty)
            try await install("Counter")
            active(1)
            layout.setPageCount(3)
            layout.setPageIndex(2, forModuleID: id)
        case "update":
            precondition(layout.pageIndex(forModuleID: id) == 2)
            active(1)
            let old = registry.enabledModules[0]
            try await install("Counter2")
            active(5)
            precondition(old !== registry.modules[0] && layout.pageIndex(forModuleID: id) == 2)
            registry.setEnabled(false, for: registry.modules[0])
        case "enable", "safe":
            precondition(registry.enabledModules.isEmpty && registry.modules.first is any DeferredModule)
            let info = library.plugins.installed(id)!.info
            precondition(!loaded(info))
            if phase == "enable" {
                library.enablePlugin(registry.modules[0])
                precondition(loaded(info))
                active(5)
            }
        case "remove":
            active(5)
            library.removePlugin(registry.modules[0], from: layout)
            precondition(registry.modules.isEmpty && layout.pageIndex(forModuleID: id) == 0)
            let remaining = try FileManager.default.contentsOfDirectory(atPath: archive.path)
            precondition(remaining.isEmpty && FileManager.default.fileExists(atPath: root.appendingPathComponent("Counter2.notchplugin").path))
        case "gone":
            precondition(registry.modules.isEmpty && library.plugins.installed(id) == nil)
        default: fatalError("未知测试阶段")
        }
        registry.shutdown()
        try PropertyListSerialization.data(fromPropertyList: defaults.values, format: .binary, options: 0).write(to: saved)
        print("PASS native plugin · \(phase)")
    }
}
