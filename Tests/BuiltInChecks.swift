import Foundation
import SwiftUI

/// 只在当前进程保存选项，避免读写用户正在使用的模块配置。
private final class CheckDefaults: UserDefaults {
    private(set) var entries: [String: Data] = [:]
    override func data(forKey key: String) -> Data? { entries[key] }
    override func set(_ value: Any?, forKey key: String) { entries[key] = value as? Data }
    override func removeObject(forKey key: String) { entries.removeValue(forKey: key) }
}

@MainActor
private final class CheckHost: ModuleHost {
    var requests: [Duration] = []
    func reveal(for duration: Duration) -> Bool {
        requests.append(duration)
        return false // 展开被拒仍然要保留用户选择的文件。
    }
    func presentEditor(title: String, content: AnyView) -> Bool { fatalError("不应请求编辑窗口") }
    func dismissEditor() { fatalError("不应关闭编辑窗口") }
}

@main
struct BuiltInChecks {
    @MainActor
    static func main() async throws {
        let manager = FileManager.default
        let directory = URL(fileURLWithPath: manager.currentDirectoryPath, isDirectory: true)
            .appendingPathComponent("build/file-shelf-\(UUID())", isDirectory: true)
        defer { try? manager.removeItem(at: directory) }
        let snapshot = ShelfSnapshot("files", directory: directory)
        checkLegacyOptions(snapshot)
        checkTicks()
        try await checkSampling()
        try checkShelfRestoration(snapshot, directory: directory)
        checkFiles(snapshot)
        checkShelfClear(snapshot)
        print("基础模块检查通过 · 旧配置、计数回绕、按需采样、快捷操作、批量去重、失效定位、清空确认、默认恢复路径与移除")
    }

    /// 固定 0.3.2 的偏好键与原始 JSON，避免新编码器和新解码器同时更名时漏检。
    @MainActor
    private static func checkLegacyOptions(_ snapshot: ShelfSnapshot) {
        let defaults = CheckDefaults()
        let cpu = Data(#"{"interval":2000,"showsCores":false,"showsMemoryBreakdown":false}"#.utf8)
        let files = Data(#"{"showsFolder":false,"removeAfterDrag":true}"#.utf8)
        defaults.set(cpu, forKey: "modules.options.system-monitor")
        defaults.set(files, forKey: "modules.options.file-shelf")
        let previous = defaults.entries
        let monitor = SystemMonitorModule(defaults: defaults)
        let shelf = FileShelfModule(defaults: defaults, snapshot: snapshot)
        precondition(monitor.options.interval == .relaxed && !monitor.options.showsCores)
        precondition(!monitor.options.showsMemoryBreakdown && !monitor.isSampling)
        precondition(shelf.id == "dev.notchbase.file-shelf" && shelf.isEnabledByDefault)
        precondition(!shelf.options.showsFolder && shelf.options.removeAfterDrag && shelf.options.restoreOnLaunch)
        precondition(defaults.entries == previous)
        shelf.restoreDefaults()
        precondition(defaults.entries == ["modules.options.system-monitor": cpu])
    }

    @MainActor
    private static func checkShelfRestoration(_ snapshot: ShelfSnapshot, directory: URL) throws {
        let manager = FileManager.default
        let defaults = CheckDefaults()
        func makeShelf() -> FileShelfModule { FileShelfModule(defaults: defaults, snapshot: snapshot) }
        let shelf = makeShelf()
        precondition(shelf.options.restoreOnLaunch && shelf.files.isEmpty)
        precondition(!manager.fileExists(atPath: directory.path) && defaults.entries.isEmpty)
        // 缺失或离线的原件也能保留，测试不创建任何源文件。
        let file = URL(fileURLWithPath: "/Fixture/离线 文档 #1.txt", isDirectory: false)
        let folder = URL(fileURLWithPath: "/Fixture/Projects", isDirectory: true)
        precondition(shelf.receiveFiles([file, folder]))
        let legacy = try Data(contentsOf: directory.appending(path: "files.plist"))
        let paths = try PropertyListDecoder().decode([String].self, from: legacy)
        precondition(paths == [file.path, folder.path + "/"], "旧版路径列表必须保留文件夹标记")
        precondition(shelf.snapshotWarning == nil && makeShelf().files == [file, folder])
        precondition(defaults.entries.isEmpty && shelf.quitWarning == nil)
        precondition(shelf.receiveFiles([folder, folder]) && makeShelf().files == [folder, file])
        shelf.activationDidChange(isActive: false)
        shelf.activationDidChange(isActive: true)
        precondition(shelf.files == [folder, file] && makeShelf().files == shelf.files)
        shelf.options.removeAfterDrag = true
        shelf.finishDrag([file], copied: false)
        precondition(makeShelf().files == [folder, file])
        shelf.finishDrag([file], copied: true)
        precondition(makeShelf().files == [folder])
        shelf.options.restoreOnLaunch = false
        let deleted = try snapshot.load()
        precondition(deleted.isEmpty && shelf.files == [folder] && makeShelf().files.isEmpty)
        let work: any ModuleWithTemporaryWork = shelf
        precondition(work.replacementWarning != nil, "关闭恢复后，替换实例会丢失当前列表")
        shelf.clear()
        precondition(work.replacementWarning == nil)
        precondition(shelf.receiveFiles([folder]))
        precondition(work.disableWarning == nil && work.quitWarning == nil)
        shelf.activationDidChange(isActive: false)
        precondition(work.replacementWarning != nil, "停用期间更新也应保留临时列表")
        shelf.activationDidChange(isActive: true)
        precondition(shelf.files == [folder] && makeShelf().files.isEmpty)

        // 显式关闭优先于默认值。再次打开时以当前列表为准。
        try snapshot.save([file.path])
        let off = makeShelf()
        precondition(!off.options.restoreOnLaunch && off.files.isEmpty)
        precondition(off.discardRestoredContent() && !makeShelf().options.restoreOnLaunch)
        let discarded = try snapshot.load()
        precondition(discarded.isEmpty)
        shelf.options.restoreOnLaunch = true
        precondition(work.replacementWarning == nil && makeShelf().files == [folder])
        shelf.clear()
        precondition(makeShelf().files.isEmpty && makeShelf().options.restoreOnLaunch)
        try snapshot.save(["relative", "file://remote/path", "//server/path", file.path,
                           "/bad\0path", folder.path + "/", file.path])
        let restored = makeShelf()
        precondition(restored.files == [file, folder] && restored.page == 0)
        precondition(restored.discardRestoredContent() && restored.files.isEmpty)
        let removed = try snapshot.load()
        precondition(removed.isEmpty && makeShelf().options.restoreOnLaunch)
        precondition(makeShelf().files.isEmpty && makeShelf().options.removeAfterDrag)

        // 可写但无法解码时，先保护旧副本。再次投放时重读，成功后合并列表。
        precondition(restored.receiveFiles([file]))
        let destination = try manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil).first!
        let damaged = Data("bad plist".utf8)
        try damaged.write(to: destination)
        let blocked = makeShelf()
        precondition(!blocked.receiveFiles([folder]) && blocked.snapshotWarning != nil && blocked.files.isEmpty)
        let preserved = try Data(contentsOf: destination)
        precondition(preserved == damaged)
        try snapshot.save([file.path])
        precondition(blocked.receiveFiles([folder]) && blocked.snapshotWarning == nil)
        precondition(makeShelf().files == [folder, file])
        try damaged.write(to: destination)
        let disabled = makeShelf()
        disabled.options.restoreOnLaunch = false
        precondition(disabled.receiveFiles([folder]) && disabled.snapshotWarning == nil)
        precondition(!manager.fileExists(atPath: destination.path))
        disabled.options.restoreOnLaunch = true

        // 用目录替代副本文件，模拟不可写且不可安全删除的存储，保留用户列表并允许重试。
        try snapshot.save([])
        try manager.createDirectory(at: destination, withIntermediateDirectories: false)
        precondition(makeShelf().snapshotWarning != nil)
        precondition(restored.receiveFiles([folder]) && restored.snapshotWarning != nil)
        restored.activationDidChange(isActive: false)
        precondition(restored.replacementWarning != nil, "保存失败的列表在停用后仍需保护")
        restored.activationDidChange(isActive: true)
        precondition(!restored.discardRestoredContent() && restored.snapshotWarning != nil)
        precondition(restored.files == [folder, file] && makeShelf().options.restoreOnLaunch)
        try manager.removeItem(at: destination)
        precondition(restored.discardRestoredContent() && restored.snapshotWarning == nil && restored.files.isEmpty)
    }

    private static func checkTicks() {
        let zero = CPUTicks(user: 0, system: 0, idle: 0, nice: 0)
        let start = CPUTicks(user: .max - 1, system: 5, idle: .max, nice: 0)
        let end = CPUTicks(user: 0, system: 6, idle: 3, nice: 1)
        let busy = CPUTicks(user: 2, system: 0, idle: 0, nice: 0)
        let load = CPULoad.between([start, zero], [end, busy])
        precondition(load?.cores == [0.5, 1] && load?.total == 0.6)
        precondition(CPULoad.between([], [busy]) == nil)
        precondition(CPULoad.between([busy], [end, busy]) == nil)
        precondition(CPULoad.between([busy], [busy]) == nil)
        precondition(CPULoad.between([busy], [zero]) == nil)
        precondition(CPULoad.between([zero], [CPUTicks(user: 0, system: 0, idle: 42, nice: 0)])?.total == 0)
    }

    @MainActor
    private static func checkSampling() async throws {
        let defaults = CheckDefaults()
        defaults.set(Data([0xff]), forKey: "modules.options.system-monitor")
        let monitor = SystemMonitorModule(defaults: defaults)
        precondition(monitor.options == .init())
        monitor.restoreDefaults()
        precondition(defaults.entries.isEmpty)
        precondition(!monitor.isSampling && monitor.sample == SystemSample())
        precondition(monitor.cpuLabel == "—" && monitor.memoryLabel == "—")
        let action = monitor.moduleActions[0]
        action.action()
        precondition(!monitor.options.showsCores && !monitor.isSampling)
        precondition(!SystemMonitorModule(defaults: defaults).options.showsCores)
        precondition(action.title != monitor.moduleActions[0].title)
        monitor.restoreDefaults()
        precondition(defaults.entries.isEmpty)

        // 同一轮主线程内连续启停，已排队的过期读数不得写回。
        for _ in 0..<5 {
            monitor.panelVisibilityDidChange(isVisible: true)
            monitor.panelVisibilityDidChange(isVisible: false)
        }
        try await Task.sleep(for: .milliseconds(30))
        precondition(!monitor.isSampling && monitor.sample == SystemSample())

        monitor.panelVisibilityDidChange(isVisible: true)
        monitor.panelVisibilityDidChange(isVisible: true)
        monitor.options.interval = .fast
        precondition(monitor.isSampling)
        for _ in 0..<100 {
            if monitor.sample.cpu != nil { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        precondition(!monitor.coreUsage.isEmpty && monitor.coreUsage.allSatisfy { (0...1).contains($0) })
        precondition((0...1).contains(monitor.cpuUsage) && (0...1).contains(monitor.memoryFraction))
        precondition(monitor.memoryUsed > 0 && monitor.memoryLabel != "—" && monitor.cpuLabel != "—")
        monitor.activationDidChange(isActive: false)
        let last = monitor.sample
        try await Task.sleep(for: .milliseconds(610))
        precondition(!monitor.isSampling && monitor.sample == last)
    }

    @MainActor
    private static func checkShelfClear(_ snapshot: ShelfSnapshot) {
        let shelf = FileShelfModule(defaults: CheckDefaults(), snapshot: snapshot)
        let base = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
        let files = ["A", "B", "C", "D"].map { base.appendingPathComponent($0, isDirectory: false) }
        precondition(shelf.receiveFiles(files))
        shelf.requestClear()
        precondition(shelf.confirmingClear && shelf.files == files)
        // 新投放、翻页、失效反馈和收起会废弃此前的确认，旧按钮不能清空新列表。
        precondition(shelf.receiveFiles([files[0]]))
        shelf.confirmClear()
        precondition(!shelf.confirmingClear && shelf.files == files)
        shelf.requestClear()
        shelf.movePage(forward: true)
        precondition(!shelf.confirmingClear)
        shelf.requestClear()
        shelf.reportMissingFile(files[0])
        precondition(!shelf.confirmingClear && shelf.page == 0)
        shelf.requestClear()
        shelf.panelVisibilityDidChange(isVisible: false)
        precondition(!shelf.confirmingClear && shelf.files == files)
        shelf.requestClear()
        shelf.activationDidChange(isActive: false)
        precondition(!shelf.confirmingClear && shelf.files == files)
        shelf.activationDidChange(isActive: true)
        shelf.requestClear()
        shelf.cancelClear()
        shelf.confirmClear()
        precondition(shelf.files == files)
        shelf.requestClear()
        shelf.confirmClear()
        precondition(!shelf.confirmingClear && shelf.files.isEmpty && shelf.unavailable == nil)
    }

    @MainActor
    private static func checkFiles(_ snapshot: ShelfSnapshot) {
        let defaults = CheckDefaults()
        let shelf = FileShelfModule(defaults: defaults, snapshot: snapshot)
        let host = CheckHost()
        shelf.connect(to: host)
        precondition(shelf.moduleActions.count == 1 && shelf.pageCount == 0 && host.requests.isEmpty)
        let web = URL(string: "https://example.org")!
        shelf.acceptSelection([web])
        precondition(host.requests.isEmpty)
        let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
        let active = [root.appendingPathComponent("README.md"), root.appendingPathComponent("docs", isDirectory: true)]
        let missing = root.appendingPathComponent(UUID().uuidString, isDirectory: false)
        precondition(FileDragSourceView.firstUnavailable(in: active) == nil)
        precondition(FileDragSourceView.firstUnavailable(in: active + [missing]) == missing)
        shelf.acceptSelection(active)
        precondition(shelf.files == active && host.requests == [.seconds(3)])
        precondition(shelf.receiveFiles([missing, missing]) && shelf.files.count == 3)
        let before = shelf.files
        let batch = (0..<1000).map { root.appendingPathComponent("batch/\($0)/同名.txt", isDirectory: false) }
        precondition(shelf.receiveFiles(batch + batch + [web]))
        precondition(shelf.files == batch + before && shelf.pageCount == 335)
        shelf.movePage(forward: false)
        precondition(shelf.page == 334 && shelf.visibleFiles.count == 1)
        precondition(shelf.receiveFiles([batch[0]]) && shelf.page == 0 && shelf.visibleFiles.count == 3)
        shelf.reportMissingFile(missing)
        precondition(shelf.unavailable == missing && shelf.page == 333 && shelf.visibleFiles.contains(missing))
        precondition(shelf.receiveFiles([missing]) && shelf.unavailable == nil && shelf.page == 0)
        precondition(shelf.files.first == missing && shelf.files.count == 1003)
        shelf.options.removeAfterDrag = true
        shelf.movePage(forward: false)
        shelf.finishDrag([active[1]], copied: false)
        precondition(shelf.page == 334 && shelf.files.last == active[1])
        shelf.finishDrag([active[1]], copied: true)
        precondition(shelf.page == 333 && shelf.pageCount == 334 && shelf.visibleFiles.count == 3)
        shelf.options.restoreOnLaunch = false
        precondition(FileShelfModule(defaults: defaults, snapshot: snapshot).files.isEmpty)
        shelf.restoreDefaults()
        precondition(defaults.entries.isEmpty && shelf.files.count == 1002)
        precondition(FileShelfModule(defaults: defaults, snapshot: snapshot).files == shelf.files)
        shelf.clear()
        precondition(shelf.page == 0 && shelf.pageCount == 0 && shelf.visibleFiles.isEmpty)
        precondition(FileDragSourceView.firstUnavailable(in: active) == nil)
    }
}
