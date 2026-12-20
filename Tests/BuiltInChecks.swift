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
        checkLegacyOptions()
        checkTicks()
        try await checkSampling()
        checkFiles()
        checkShelfClear()
        print("基础模块检查通过 · 0.3.2 配置、计数回绕、按需采样、快捷操作、批量去重、失效定位、清空确认和仅保留临时引用")
    }

    /// 固定 0.3.2 的偏好键与原始 JSON，避免新编码器和新解码器同时更名时漏检。
    @MainActor
    private static func checkLegacyOptions() {
        let defaults = CheckDefaults()
        let cpu = Data(#"{"interval":2000,"showsCores":false,"showsMemoryBreakdown":false}"#.utf8)
        let files = Data(#"{"showsFolder":false,"removeAfterDrag":true}"#.utf8)
        defaults.set(cpu, forKey: "modules.options.system-monitor")
        defaults.set(files, forKey: "modules.options.file-shelf")
        let previous = defaults.entries
        let monitor = SystemMonitorModule(defaults: defaults)
        let shelf = FileShelfModule(defaults: defaults)
        precondition(monitor.options.interval == .relaxed && !monitor.options.showsCores)
        precondition(!monitor.options.showsMemoryBreakdown && !monitor.isSampling)
        precondition(!shelf.options.showsFolder && shelf.options.removeAfterDrag)
        precondition(defaults.entries == previous)
        shelf.restoreDefaults()
        precondition(defaults.entries == ["modules.options.system-monitor": cpu])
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
    private static func checkShelfClear() {
        let shelf = FileShelfModule(defaults: CheckDefaults())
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
    private static func checkFiles() {
        let defaults = CheckDefaults()
        let shelf = FileShelfModule(defaults: defaults)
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
        shelf.restoreDefaults()
        precondition(defaults.entries.isEmpty && shelf.files.count == 1002)
        precondition(FileShelfModule(defaults: defaults).files.isEmpty)
        shelf.clear()
        precondition(shelf.page == 0 && shelf.pageCount == 0 && shelf.visibleFiles.isEmpty)
        precondition(FileDragSourceView.firstUnavailable(in: active) == nil)
    }
}
