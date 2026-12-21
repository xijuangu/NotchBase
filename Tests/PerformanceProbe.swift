import Combine
import Darwin
import Foundation

/// 探针只在内存中模拟开关。注册表、分页和模块偏好均从空配置开始。
private final class ProbeDefaults: UserDefaults {
    private var options: [String: Any] = [:]
    override func stringArray(forKey key: String) -> [String]? { options[key] as? [String] }
    override func dictionary(forKey key: String) -> [String: Any]? { options[key] as? [String: Any] }
    override func bool(forKey key: String) -> Bool { options[key] as? Bool ?? false }
    override func integer(forKey key: String) -> Int { options[key] as? Int ?? 0 }
    override func data(forKey key: String) -> Data? { options[key] as? Data }
    override func set(_ value: Any?, forKey key: String) { options[key] = value }
    override func removeObject(forKey key: String) { options.removeValue(forKey: key) }
}

private struct Resources {
    let time = ProcessInfo.processInfo.systemUptime
    let cpuSeconds: Double
    let rssMiB: Double

    init() {
        var usage = rusage()
        let result = getrusage(RUSAGE_SELF, &usage)
        precondition(result == 0)
        cpuSeconds = Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec)
            + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1_000_000

        var info = mach_task_basic_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: info) / MemoryLayout<integer_t>.size)
        let status = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }
        precondition(status == KERN_SUCCESS)
        rssMiB = Double(info.resident_size) / 1_048_576
    }
}

@main @MainActor
struct PerformanceProbe {
    static func main() async throws {
        print("无界面模块探针 · 进程 CPU 秒和起止 RSS 含 Swift 运行时")
        let defaults = ProbeDefaults()
        let shelves = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: shelves) }
        let registry = ModuleRegistry(defaults: defaults)
        let layout = PageLayout(defaults: defaults)
        BuiltInModules.register(in: registry, defaults: defaults, shelfDirectory: shelves)
        guard let monitor = registry.modules.first as? SystemMonitorModule,
              let shelf = registry.modules.last as? FileShelfModule else { fatalError("缺少基础模块") }
        shelf.options.restoreOnLaunch = false // 单独测量内存中的路径去重和投放路由。
        var count = 0
        let token = monitor.$sample.dropFirst().sink { _ in count += 1 }
        defer { token.cancel(); registry.shutdown() }

        func measure(_ label: String, visible: Bool) async throws {
            registry.present(visible ? registry.enabledIDs : [])
            let start = Resources()
            let previous = count
            try await Task.sleep(for: .seconds(2))
            let end = Resources()
            let published = count - previous
            print(label, String(format: "用时 %.3f s · CPU %.6f s · RSS %.2f → %.2f MiB · 采样发布 %d 次",
                end.time - start.time, end.cpuSeconds - start.cpuSeconds, start.rssMiB, end.rssMiB, published))
            precondition(visible ? published > 0 : published == 0)
        }

        for module in registry.modules { registry.setEnabled(false, for: module) }
        try await measure("全部停用", visible: false)
        for module in registry.modules { registry.setEnabled(true, for: module) }
        try await measure("启用隐藏", visible: false)
        try await measure("两张可见", visible: true)
        try await measure("收起空闲", visible: false)
        precondition(!monitor.isSampling)

        let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
        let files = (0..<1000).map { root.appendingPathComponent("build/perf/\($0)/同名.txt", isDirectory: false) }
        let batch = files + files
        let route = medianTime {
            var hits = 0
            for _ in 0..<10_000 where FileTransfer.receiver(in: registry, layout: layout) === shelf { hits += 1 }
            precondition(hits == 10_000)
        }
        let queue = medianTime {
            let accepted = shelf.receiveFiles(batch)
            precondition(accepted && shelf.files.count == files.count)
            shelf.clear()
        }
        print("7 轮中位数 · 仅内存操作，使用合成文件地址")
        print(String(format: "投放目标选择 10,000 次 %.3f ms · 2,000 条去重为 1,000 条并清空 %.3f ms",
                     route * 1000, queue * 1000))
    }

    private static func medianTime(_ body: () -> Void) -> Double {
        body() // 预热一次，不计入中位数。
        let clock = ProcessInfo.processInfo
        return (0..<7).map { _ in
            let start = clock.systemUptime
            body()
            return clock.systemUptime - start
        }.sorted()[3]
    }
}
