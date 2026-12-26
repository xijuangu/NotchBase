import AppKit
import SwiftUI

@MainActor
private final class Receiver: FileDropReceiving {
    let id: String
    let title = "投放测试"
    let icon = "square"
    init(_ id: String) { self.id = id }
    func receiveFiles(_ urls: [URL]) -> Bool { !urls.isEmpty }
    func makeExpandedView() -> AnyView { AnyView(EmptyView()) }
}

@main
struct ModuleChecks {
    private struct Options: Codable, Equatable { var label = "默认值" }

    @MainActor
    static func main() {
        let suite = "dev.notchbase.module-checks." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let shelves = URL.temporaryDirectory.appending(path: suite, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: shelves) }
        let registry = ModuleRegistry(defaults: defaults)
        let layout = PageLayout(defaults: defaults)
        layout.setPageCount(2)
        precondition(registry.modules.isEmpty && registry.enabledModules.isEmpty)
        precondition(FileTransfer.receiver(in: registry, layout: layout) == nil)
        let a = Receiver("first")
        let b = Receiver("second")
        registry.register(a)
        registry.register(b)
        layout.setPageIndex(1, forModuleID: a.id)
        precondition(FileTransfer.receiver(in: registry, layout: layout) === b)
        layout.setCurrentPage(1)
        precondition(FileTransfer.receiver(in: registry, layout: layout) === a)
        registry.setEnabled(false, for: a)
        precondition(FileTransfer.receiver(in: registry, layout: layout) === b)
        registry.setEnabled(false, for: b)
        precondition(FileTransfer.receiver(in: registry, layout: layout) == nil)

        let first = ModuleSettingsStore(a.id, initial: Options(), defaults: defaults)
        let second = ModuleSettingsStore(b.id, initial: Options(), defaults: defaults)
        first.save(Options(label: "A"))
        second.save(Options(label: "B"))
        precondition(ModuleSettingsStore(a.id, initial: Options(), defaults: defaults).load().label == "A")
        first.save(first.initial)
        precondition(first.load() == first.initial && second.load().label == "B")
        defaults.set(Data([255]), forKey: "modules.options.second")
        precondition(second.load() == second.initial)
        precondition(layout.pageIndex(forModuleID: a.id) == 1 && !registry.isEnabled(a))

        let file = URL(fileURLWithPath: "/tmp/示例 1.txt")
        let directory = URL(fileURLWithPath: "/tmp/示例", isDirectory: true)
        let web = URL(string: "https://example.org/test")!
        let remote = URL(string: "file://example.org/share")!
        let urls = FileTransfer.localURLs([web, file, file, remote, directory])
        precondition(urls.map(\.path) == [file, directory].map { $0.standardizedFileURL.path })

        // 在首次启动与下次启动之间，显式选择应当覆盖基础模块默认值。
        let standard = ModuleRegistry(defaults: defaults)
        BuiltInModules.register(in: standard, defaults: defaults, shelfDirectory: shelves)
        precondition(standard.enabledModules.map(\.id) == ["dev.notchbase.system-monitor", "dev.notchbase.file-shelf"])
        guard let monitor = standard.modules.first as? SystemMonitorModule,
              let transfer = standard.modules.last as? FileShelfModule else { fatalError("缺少基础模块") }
        monitor.options.interval = .slow
        transfer.options.removeAfterDrag = true
        precondition(transfer.receiveFiles([file, file, directory, remote]))
        precondition(transfer.files.count == 2)
        transfer.finishDrag([file], copied: false)
        precondition(transfer.files.count == 2)
        transfer.finishDrag([file], copied: true)
        precondition(transfer.files.count == 1)
        precondition(!String(describing: defaults.persistentDomain(forName: suite)).contains(file.lastPathComponent))
        standard.setEnabled(false, for: transfer)
        let reopened = ModuleRegistry(defaults: defaults)
        BuiltInModules.register(in: reopened, defaults: defaults, shelfDirectory: shelves)
        precondition(reopened.enabledModules.map(\.id) == ["dev.notchbase.system-monitor"])
        guard let restored = reopened.modules.last as? FileShelfModule else { fatalError("缺少文件中转") }
        precondition((reopened.modules.first as? SystemMonitorModule)?.options.interval == .slow)
        precondition(FileTransfer.receiver(in: reopened, layout: layout) == nil)
        reopened.setEnabled(true, for: restored)
        precondition(restored.files.map(\.path) == [directory.standardizedFileURL.path])
        precondition(reopened.remove(restored) && reopened.restore(restored.id))
        guard let fresh = reopened.modules.last as? FileShelfModule else { fatalError("未能重新添加文件中转") }
        precondition(fresh.options.restoreOnLaunch && fresh.files.isEmpty)
        standard.setEnabled(false, for: monitor)
        precondition(standard.enabledModules.isEmpty)

        let normal = IslandMotion(reduced: false)
        let reduced = IslandMotion(reduced: true)
        precondition(normal.closingDuration < 0.4 && normal.residueDuration < normal.closingDuration)
        precondition(normal.openingDuration <= 0.4 && normal.conversionDuration <= 0.4)
        precondition(reduced.openingDuration < normal.openingDuration && reduced.closingDuration < normal.closingDuration)
        precondition(reduced.resize == nil && reduced.page == nil && reduced.sample == nil && reduced.press == nil)
        let geometry = ScreenGeometry(screenFrame: CGRect(x: -1440, y: 0, width: 1440, height: 900),
                                      menubarHeight: 30, notchRect: nil)
        let target = FileDropController.dropRect(geometry: geometry, panelRect: nil)
        precondition(target.midX == -720 && target.maxY == 900 && target.contains(geometry.triggerRect))
        let expanded = FileDropController.dropRect(geometry: geometry,
            panelRect: CGRect(x: -925, y: 560, width: 410, height: 340))
        precondition(expanded.height == 340)
        print("底座检查通过 · 监控与文件中转注册、关闭偏好、取消拖出、空注册表、独立配置与重置、投放路由、地址过滤、多屏几何及动效策略")
    }
}
