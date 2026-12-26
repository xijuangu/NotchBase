import CryptoKit
import SwiftUI

@MainActor
private final class ExamplePlugin: HostedModule {
    let id: String
    let icon = "plus.circle"
    let title = "随手计数"
    var active = false
    var visible = false
    weak var host: (any ModuleHost)?
    init(_ id: String) { self.id = id }
    func makeExpandedView() -> AnyView { AnyView(Text("计数")) }
    func connect(to host: any ModuleHost) { self.host = host }
    func activationDidChange(isActive: Bool) { active = isActive }
    func panelVisibilityDidChange(isVisible: Bool) { visible = isVisible }
}

@MainActor
private final class Editor: ModuleEditorPresenting {
    let isEditing = false
    func open(owner: String, title: String, content: AnyView) -> Bool { false }
    func close(owner: String) {}
}

@main @MainActor
enum PluginChecks {
    private static func checkLegacyPackages(defaults: UserDefaults, folder: URL, approved: PluginPackage) throws {
        let timer = approved.info.id, monitor = "dev.notchbase.system-monitor", links = "dev.notchbase.quick-access"
        var loads = 0
        let backend = PluginStore.Backend(verify: { _ in }, load: { _ in
            loads += 1
            return ExamplePlugin(timer)
        })
        let prior = ModuleRegistry(defaults: defaults)
        let store = ModuleLibrary(registry: prior, defaults: defaults, pluginDirectory: folder, backend: backend)
        let review = try store.plugins.inspect(approved, filename: "Timer.notchplugin")
        review.trusted = true
        try store.plugins.install(review)
        prior.shutdown()
        // 旧排序还包含一份损坏的安装记录和一个已经移除的随附模块。
        let key = "modules.nativePlugins.v1"
        var records = defaults.dictionary(forKey: key)!
        records[monitor] = Data("broken".utf8)
        defaults.set(records, forKey: key)
        defaults.set([monitor, "quick-access", "focus-timer", "system-monitor", timer, links], forKey: "modules.order")
        defaults.set(["system-monitor": false, "focus-timer": false], forKey: "modules.enabledOverrides")
        defaults.set(["quick-access"], forKey: "modules.removed")
        for pass in 0..<3 {
            let registry = ModuleRegistry(defaults: defaults)
            let library = ModuleLibrary(registry: registry, defaults: defaults, pluginDirectory: folder,
                                        safeMode: pass == 0, backend: backend)
            for id in [monitor, timer, links] {
                registry.bundle(id, "随手计数", installedPackages: library.plugins.installedIDs) { ExamplePlugin(id) }
            }
            library.restore()
            precondition(registry.modules.map(\.id) == [monitor, timer] && registry.removedBundles.map(\.id) == [links])
            precondition(registry.isBundled(registry.modules[0]) && !registry.isEnabled(registry.modules[0]),
                         "损坏的独立包收据不应覆盖随附版的停用选择")
            let package = registry.modules[1]
            precondition(registry.isPlugin(package) && registry.isEnabled(package) == (pass == 1))
            precondition(loads == (pass == 0 ? 1 : 2), "安全模式和停用后的重启都不能加载独立代码")
            if pass == 1 { registry.setEnabled(false, for: package) }
            if pass == 2 {
                precondition(registry.restore(links) && registry.modules.map(\.id) == [links, monitor, timer])
            }
            registry.shutdown()
        }
        print("多份同标识安装通过 · 有效收据、损坏收据、已移除、首次安全模式与停用后重启")
    }

    static func main() async throws {
        let token = "dev.notchbase.plugin-checks." + UUID().uuidString
        let defaults = UserDefaults(suiteName: token)!
        let root = FileManager.default.temporaryDirectory.appending(path: token, directoryHint: .isDirectory)
        defer {
            defaults.removePersistentDomain(forName: token)
            try? FileManager.default.removeItem(at: root)
        }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let folder = root.appending(path: "Plugins")
        let path = root.appending(path: "随手计数.notchplugin")
        let id = "org.example.counter"
        func sample(_ version: String = "1.0.0", _ fields: [String:Any] = [:]) throws -> Data {
            let bytes = Data(version.utf8)
            let body: [String:Any] = [
                "format": 1, "platform": "macos-arm64", "id": id, "title": "随手计数",
                "author": "NotchBase", "summary": "测试", "version": version,
                "payload": bytes.base64EncodedString(),
                "sha256": SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
            ]
            return try JSONSerialization.data(withJSONObject: body.merging(fields) { _,new in new }, options: [.sortedKeys])
        }
        let cases = try Data(contentsOf: URL(fileURLWithPath: "Tests/Contracts/plugin-requirements.json"))
        for entry in try JSONSerialization.jsonObject(with: cases) as! [[String: Any]] {
            let name = entry["name"] as! String
            let fields = entry["fields"] as! [String: Any]
            let expected = entry["result"] as! String
            let bytes = try sample("1.0.0", fields)
            do {
                _ = try PluginPackage.parse(bytes)
                precondition(expected == "accept", "应拒绝 \(name)")
            } catch {
                precondition(expected != "accept", "\(name) · \(error.localizedDescription)")
                if expected == "upgrade" {
                    precondition(error.localizedDescription.contains(fields["minimumHostVersion"] as! String) &&
                                 error.localizedDescription.contains(PluginPackage.currentHostVersion), name)
                }
                if let field = entry["errorField"] as? String, !error.localizedDescription.contains(field) {
                    print("\(name) 应指出 \(field) · \(error.localizedDescription)")
                    exit(1)
                }
            }
        }
        let original = try sample()
        func invalid(_ data: Data) {
            precondition((try? PluginPackage.parse(data)) == nil)
        }
        for (key, value): (String, Any) in [
            ("platform","windows-x64"), ("version","01.0.0"), ("version","2.0"), ("version","2.2.65536"),
            ("author"," A"), ("author","\u{202e}"), ("title",String(repeating:"a",count:41)),
            ("summary","\n"), ("id","shared.bad"), ("id","../hello"), ("id","test.host-"),
            ("payload","AA=="), ("payload","@@"), ("sha256","bad"), ("script", "ls"), ("format",true)
        ] { invalid(try sample("1.0.0", [key:value])) }
        let source = String(decoding: original, as: UTF8.self)
        for extra in ["\"format\":1,", "\"payload\":\"YQ==\",", "\"x\":null,"] {
            invalid(Data(("{" + extra + String(source.dropFirst())).utf8))
        }
        invalid(Data(source.replacingOccurrences(of: "\"format\":1", with: "\"format\":1.0").utf8))
        invalid(Data((source.dropLast() + ",}").utf8))
        invalid(Data(count: 12*1024*1024+1))
        try original.write(to: path)
        let shortcut = root.appending(path: "link.notchplugin")
        try FileManager.default.createSymbolicLink(at: shortcut, withDestinationURL: path)
        precondition((try? PluginPackage.read(shortcut)) == nil)
        let hiddenName = root.appending(path: "Counter\u{202e}.notchplugin")
        try original.write(to: hiddenName)
        precondition((try? PluginPackage.read(hiddenName)) == nil)
        precondition((try? PluginPackage.read(URL(string:"https://example.org/card.notchplugin")!)) == nil)
        precondition((try? SharedCard.parse(original)) == nil)

        var requests = [String]()
        var verified = [String]()
        let backend = PluginStore.Backend(verify: { url in
            let value = try String(contentsOf: url, encoding: .utf8)
            if value == "8.0.0" { throw CocoaError(.fileReadCorruptFile) }
            verified.append(value)
        }, load: { url in
            let value = try String(contentsOf: url, encoding: .utf8)
            // The production loader verifies the signature before it executes the entry point.
            if value == "8.0.0" { throw CocoaError(.fileReadCorruptFile) }
            requests.append(value)
            return ExamplePlugin(value == "9.0.0" ? "org.example.other" : id)
        })
        func make(_ registry: ModuleRegistry, safe: Bool = false) -> ModuleLibrary {
            ModuleLibrary(registry: registry, defaults: defaults, pluginDirectory: folder, safeMode: safe, backend: backend)
        }
        func inspect(_ library: ModuleLibrary, _ data: Data, at url: URL? = nil) async throws {
            let file = url ?? path
            try data.write(to: file)
            precondition(library.open([file]))
            let deadline = ContinuousClock.now + .seconds(5)
            while library.reading && .now < deadline { try await Task.sleep(for: .milliseconds(5)) }
            precondition(!library.reading)
        }
        func expectReport(_ library: ModuleLibrary, _ last: String, _ stage: String = "暂无记录",
                          _ outcome: String = "暂无记录", version: String? = nil) {
            guard let review = library.plugins.details(id), let report = review.diagnosticText else {
                fatalError("未生成安装诊断")
            }
            let fields = report.components(separatedBy: "\n")
            precondition(fields.count == 7 && fields[0] == "平台  macOS arm64")
            precondition(fields[1].hasPrefix("NotchBase  ") && fields[2] == "模块标识  \(id)")
            precondition(fields[3] == "模块版本  \(version ?? last)" && fields[4] == "最近一次正常加载  \(last)")
            precondition(fields[5] == "失败阶段  \(stage)" && fields[6] == "恢复结果  \(outcome)")
            precondition(!report.contains("随手计数") && !report.contains("notchplugin") && !report.contains("/"))
        }
        let layout = PageLayout(defaults: defaults)
        layout.setPageCount(3)
        let first = ModuleRegistry(defaults: defaults)
        first.register(ExamplePlugin("org.example.preinstalled"))
        let runtime = ModuleRuntime(registry: first, editor: Editor()) { _,_,_ in true }
        runtime.connect()
        let library = make(first)
        try await inspect(library, try sample("1.0.0",["id":"org.example.preinstalled"]))
        precondition(library.error != nil && library.pluginReview == nil)
        try await inspect(library, original)
        let cancelled = library.pluginReview!
        precondition(verified.isEmpty && requests.isEmpty && first.modules.count == 1)
        precondition(!cancelled.trusted && !library.confirm(cancelled))
        library.pluginReview = nil
        try await inspect(library, original)
        cancelled.trusted = true
        precondition(!library.confirm(cancelled))
        precondition(requests.isEmpty && verified.isEmpty)
        let accepted = library.pluginReview!
        precondition(accepted.diagnosticText == nil)
        try sample("2.0.0").write(to: path)
        precondition(!accepted.trusted)
        accepted.trusted = true
        precondition(library.confirm(accepted))
        precondition(requests == ["1.0.0"] && !library.confirm(accepted))
        precondition(library.lastImport?.result == "已安装" && library.lastImport?.requestID == accepted.id)
        let installed = first.modules.last as! ExamplePlugin
        precondition(installed.id == id && first.isEnabled(installed) && installed.active)
        layout.setPageIndex(2, forModuleID: id)
        first.present([id])
        precondition(installed.visible && installed.host != nil)
        let oldHost = installed.host!
        for data in [try sample("0.9.0"), try sample("1.0.0",["summary":"不同内容"]), try sample("2.0.0",["author":"其他人"])] {
            try await inspect(library, data)
            precondition(library.error != nil && library.pluginReview == nil)
        }
        try await inspect(library, original)
        precondition(library.pluginReview?.installed == true)
        expectReport(library, "1.0.0")
        precondition(library.pluginReview?.diagnosticText == library.plugins.details(id)?.diagnosticText)
        library.pluginReview = nil
        // An incompatible update must not reach the module, even when replacing a trusted version.
        try await inspect(library, sample("2.0.0", ["format": 2, "minimumHostVersion": "99.0.0", "capabilities": []]))
        precondition(library.pluginReview == nil && library.error?.contains("99.0.0") == true)
        precondition(requests == ["1.0.0"] && first.isEnabled(installed) && installed.visible)

        // The module has no action provider. Even with consent it cannot replace the old instance.
        try await inspect(library, sample("2.0.0", ["format": 2, "minimumHostVersion": "2.5.0", "capabilities": ["actions"]]))
        let mismatch = library.pluginReview!
        precondition(mismatch.receipt.info.capabilities == [.actions] && requests == ["1.0.0"])
        mismatch.trusted = true
        precondition(!library.confirm(mismatch) && first.isEnabled(installed) && installed.visible)
        expectReport(library, "1.0.0", "校验模块", "已保留原版")
        for version in ["8.0.0", "9.0.0"] {
            try await inspect(library, try sample(version))
            library.pluginReview!.trusted = true
            precondition(!library.confirm(library.pluginReview!))
            precondition(first.isEnabled(installed) && installed.visible && library.error != nil)
            expectReport(library, "1.0.0", version == "8.0.0" ? "加载模块" : "校验模块", "已保留原版")
        }
        try await inspect(library, sample("1.1.0", ["format": 2, "minimumHostVersion": "2.5.0", "capabilities": []]))
        library.pluginReview!.trusted = true
        precondition(library.confirm(library.pluginReview!))
        expectReport(library, "1.1.0")
        let updated = first.modules.last as! ExamplePlugin
        precondition(updated !== installed && updated.visible && updated.active && updated.host != nil)
        precondition(!oldHost.reveal(for: .seconds(1)) && !installed.active && !installed.visible)
        precondition(layout.pageIndex(forModuleID: id) == 2)
        first.setEnabled(false, for: updated)
        first.shutdown()
        let count = requests.count
        let fresh = ModuleRegistry(defaults: defaults)
        let reloaded = make(fresh)
        reloaded.restore()
        let hidden = fresh.modules[0]
        precondition(!fresh.isEnabled(hidden) && requests.count == count)
        try await inspect(reloaded, try sample("1.2.0"))
        reloaded.pluginReview!.trusted = true
        precondition(reloaded.confirm(reloaded.pluginReview!))
        precondition(requests.count == count && !fresh.isEnabled(fresh.modules[0]))
        precondition(reloaded.lastImport?.result == "已更新")
        expectReport(reloaded, "1.1.0", version: "1.2.0")
        reloaded.enablePlugin(fresh.modules[0])
        precondition(requests.last == "1.2.0" && fresh.isEnabled(fresh.modules[0]))
        // 停用时更新只验证文件。首次真正加载失败，应在原位置恢复先前能用的版本。
        fresh.setEnabled(false, for: fresh.modules[0])
        let beforeBadUpdate = requests.count
        try await inspect(reloaded, try sample("9.0.0"))
        reloaded.pluginReview!.trusted = true
        precondition(reloaded.confirm(reloaded.pluginReview!) && requests.count == beforeBadUpdate)
        reloaded.enablePlugin(fresh.modules[0])
        precondition(requests.suffix(2) == ["9.0.0","1.2.0"] && reloaded.error?.contains("已恢复") == true)
        precondition(reloaded.plugins.installed(id)?.info.version == "1.2.0")
        expectReport(reloaded, "1.2.0", "校验模块", "已恢复原版")
        precondition(fresh.isEnabled(fresh.modules[0]) && layout.pageIndex(forModuleID: id) == 2)
        fresh.shutdown()

        let beforeSafeMode = requests.count
        let recovery = ModuleRegistry(defaults: defaults)
        let safe = make(recovery, safe: true)
        safe.restore()
        expectReport(safe, "1.2.0", "校验模块", "已恢复原版")
        precondition(recovery.enabledModules.isEmpty && requests.count == beforeSafeMode)
        safe.enablePlugin(recovery.modules[0])
        precondition(requests.count == beforeSafeMode)
        recovery.shutdown()

        let normal = ModuleRegistry(defaults: defaults)
        let reopened = make(normal)
        reopened.restore()
        precondition(requests.count == beforeSafeMode + 1 && normal.enabledModules.count == 1)
        normal.shutdown()
        let record = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .first { $0.pathExtension == "notchplugin" }!
        let marker = record.deletingPathExtension().appendingPathExtension("loading")
        try Data().write(to: marker)
        let suspended = ModuleRegistry(defaults: defaults)
        let rescue = make(suspended)
        rescue.restore()
        expectReport(rescue, "1.2.0", "启动中断", "已暂停加载")
        precondition(suspended.enabledModules.isEmpty && requests.count == beforeSafeMode + 1)
        rescue.enablePlugin(suspended.modules[0])
        expectReport(rescue, "1.2.0")
        precondition(suspended.enabledModules.count == 1 && requests.count == beforeSafeMode + 2)
        precondition(!FileManager.default.fileExists(atPath: marker.path))
        suspended.shutdown()
        try sample("5.0.0").write(to: record)
        let damaged = ModuleRegistry(defaults: defaults)
        let repair = make(damaged)
        repair.restore()
        expectReport(repair, "1.2.0", "校验模块", "请重新导入")
        precondition(requests.count == beforeSafeMode + 2 && damaged.enabledModules.isEmpty)
        try await inspect(repair, try sample("1.2.0"))
        repair.pluginReview!.trusted = true
        precondition(repair.confirm(repair.pluginReview!))
        precondition(repair.lastImport?.result == "已重新安装")
        precondition(damaged.enabledModules.count == 1)
        expectReport(repair, "1.2.0")
        repair.removePlugin(damaged.modules[0], from: layout)
        precondition(repair.plugins.details(id) == nil)
        precondition(damaged.modules.isEmpty && layout.pageIndex(forModuleID: id) == 0)
        precondition(FileManager.default.fileExists(atPath: path.path))
        let empty = ModuleRegistry(defaults: defaults)
        make(empty).restore()
        precondition(empty.modules.isEmpty)
        let retry = make(empty)
        try await inspect(retry, try sample("8.0.0"))
        let failed = retry.pluginReview!
        failed.trusted = true
        precondition(!retry.confirm(failed))
        guard retry.pluginReview === failed, !failed.trusted, !failed.installed,
              let diagnostic = failed.diagnosticText, diagnostic.contains("失败阶段  加载模块"),
              diagnostic.contains("恢复结果  未安装"), diagnostic.contains("最近一次正常加载  暂无记录"),
              !diagnostic.contains("随手计数"), !diagnostic.contains("/"), !diagnostic.contains("notchplugin"),
              retry.plugins.details(id) == nil, empty.modules.isEmpty else {
            print("首次加载失败应保留一次性诊断，不写入安装记录")
            exit(1)
        }
        precondition(!retry.confirm(failed))
        retry.pluginReview = nil
        try await inspect(retry, original)
        retry.pluginReview!.trusted = true
        precondition(retry.confirm(retry.pluginReview!))
        empty.shutdown()
        // Optional diagnosis written by a newer or damaged build must not affect consent.
        let key = "modules.nativePlugins.v1"
        let receipt = defaults.dictionary(forKey: key)![id] as! Data
        var json = try JSONSerialization.jsonObject(with: receipt) as! [String: Any]
        json["problem"] = ["stage": "/private/path", "recovery": "unexpected text"]
        json["lastGood"] = "not-a-version"
        defaults.set([id: try JSONSerialization.data(withJSONObject: json)], forKey: key)
        let clean = ModuleRegistry(defaults: defaults)
        let skip = make(clean, safe: true)
        skip.restore()
        expectReport(skip, "暂无记录", version: "1.0.0")
        clean.shutdown()
        let resumed = ModuleRegistry(defaults: defaults)
        let valid = make(resumed)
        valid.restore()
        expectReport(valid, "1.0.0")
        layout.setPageIndex(2, forModuleID: id)
        let step = ModuleSettingsStore(id, initial: 1, defaults: defaults)
        step.save(10)
        resumed.setEnabled(false, for: resumed.modules[0])
        try await inspect(valid, try sample("9.0.0"))
        valid.pluginReview!.trusted = true
        precondition(valid.confirm(valid.pluginReview!))
        // 在新版尚未尝试加载前，原包仍按普通降级处理。
        try await inspect(valid, original)
        precondition(valid.pluginReview == nil && valid.error != nil)
        try FileManager.default.removeItem(at: folder.appending(path: PluginPackage.digest(original) + ".notchplugin"))
        valid.enablePlugin(resumed.modules[0])
        precondition(resumed.enabledModules.isEmpty)
        expectReport(valid, "1.0.0", "读取文件", "请重新导入", version: "9.0.0")
        precondition(valid.error?.contains("重新导入原版安装文件") == true)
        resumed.shutdown()
        let paused = ModuleRegistry(defaults: defaults)
        let recover = make(paused)
        recover.restore()
        // 再次尝试启用时发现原版副本内容也有误。此前预览失效。
        try await inspect(recover, original)
        let outdated = recover.pluginReview!
        try sample("1.5.0").write(to: folder.appending(path: PluginPackage.digest(original) + ".notchplugin"))
        recover.enablePlugin(paused.modules[0])
        expectReport(recover, "1.0.0", "校验模块", "请重新导入", version: "9.0.0")
        outdated.trusted = true
        guard !recover.confirm(outdated) else {
            print("故障记录已变化，需要重新预览恢复文件")
            exit(1)
        }
        let beforeRecovery = requests.count
        for data in [try sample("0.9.0"), try sample("1.0.0", ["summary": "另一份同版文件"]),
                     try sample("1.0.0", ["author": "其他人"])] {
            try await inspect(recover, data)
            precondition(recover.pluginReview == nil && recover.error != nil)
        }
        // 用户重新下载了原文件。文件名可以变化，必须再次确认来源。
        try await inspect(recover, original, at: root.appending(path: "随手计数 (1).notchplugin"))
        guard let restore = recover.pluginReview, restore.restoresOriginal, !restore.trusted, !restore.installed,
              !recover.confirm(restore, in: layout) else {
            print("备用副本丢失后，应允许用户重新选择原件并确认恢复")
            exit(1)
        }
        restore.trusted = true
        precondition(recover.confirm(restore, in: layout))
        guard recover.lastImport?.result == "已恢复" && recover.lastImport?.requestID == restore.id else {
            print("用户确认恢复原件后，设置窗口应显示已恢复")
            exit(1)
        }
        precondition(requests.count == beforeRecovery && paused.enabledModules.isEmpty)
        precondition(layout.pageIndex(forModuleID: id) == 2 && step.load() == 10)
        expectReport(recover, "1.0.0", "校验模块", "已恢复原版")
        let recordData = defaults.dictionary(forKey: key)![id] as! Data
        let restored = try JSONSerialization.jsonObject(with: recordData) as! [String: Any]
        precondition(restored["fallback"] == nil, "同一原件不能成为自己的备用副本")
        recover.enablePlugin(paused.modules[0])
        precondition(requests.count == beforeRecovery + 1 && requests.last == "1.0.0")
        precondition(paused.enabledModules.count == 1 && step.load() == 10)
        recover.removePlugin(paused.modules[0], from: layout)
        let link = root.appending(path: "redirect")
        let target = root.appending(path: "staging")
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: false)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        let targetRegistry = ModuleRegistry(defaults: defaults)
        let redirected = ModuleLibrary(registry: targetRegistry, defaults: defaults, pluginDirectory: link.appending(path: "Plugins"), backend: backend)
        try await inspect(redirected, original)
        redirected.pluginReview!.trusted = true
        precondition(!redirected.confirm(redirected.pluginReview!) && targetRegistry.modules.isEmpty)
        precondition(!FileManager.default.fileExists(atPath: target.appending(path: "Plugins").path))
        defaults.removePersistentDomain(forName: token)
        try checkLegacyPackages(defaults: defaults, folder: folder,
            approved: PluginPackage.parse(sample("1.0.0", ["id": "dev.notchbase.focus-timer"])))
        print("原生模块通过 · 文件校验、预览不执行、同意快照、停用更新回滚、加载中断、安全模式、重启、异常诊断、备用副本丢失后重选原件、篡改与移除")
    }
}
