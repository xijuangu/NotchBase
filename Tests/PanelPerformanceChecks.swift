import AppKit
import Combine
import Darwin

private func check(_ valid: Bool, _ message: String = "", line: Int = #line) {
    guard valid else { print("面板采样失败 · 第 \(line) 行 \(message)"); exit(1) }
}

private struct Resources {
    let time = ProcessInfo.processInfo.systemUptime
    let cpu: Double
    let rss: Double

    init() {
        var usage = rusage()
        check(getrusage(RUSAGE_SELF, &usage) == 0)
        cpu = Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec) * 1000
            + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1000
        var info = mach_task_basic_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: info) / MemoryLayout<integer_t>.size)
        let status = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }
        check(status == KERN_SUCCESS)
        rss = Double(info.resident_size) / 1_048_576
    }

    func change(since start: Self) -> String {
        String(format: "wall_s=%.3f cpu_ms=%.2f rss_mib=%.2f->%.2f", time - start.time, cpu - start.cpu, start.rss, rss)
    }
}

private struct Counters {
    var visible: Set<String> = []
    var shows = 0, hides = 0, views = 0, updates = 0

    @MainActor init(_ registry: ModuleRegistry) {
        for item in registry.modules {
            let module = item as! any ModuleActionProviding
            let values = module.moduleActions[0].title.split(separator: " ").compactMap { Int($0) }
            check(values.count == 6 && values[0] == 1 && values[1] == (registry.isEnabled(item) ? 0 : 1),
                         "每张卡片应在安装后启动一次，停用时停止一次")
            check((0...1).contains(values[2] - values[3]), "可见回调应交替出现")
            if values[2] != values[3] { visible.insert(item.id) }
            shows += values[2]
            hides += values[3]
            views += values[4]
            updates += values[5]
        }
    }
}

@main @MainActor
enum PanelPerformanceChecks {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        Task { @MainActor in
            do { try await run() }
            catch { print("面板采样失败 · \(error)"); exit(1) }
            exit(0)
        }
        app.run()
    }

    static func run() async throws {
        let args = CommandLine.arguments
        let root = URL(fileURLWithPath: args[1], isDirectory: true)
        let count = Int(args[2])!, pages = Int(args[3])!, cycles = Int(args[4])!, seconds = Int(args[5])!
        let suite = "dev.notchbase.panel-perf." + UUID(uuidString: args[6])!.uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        let registry = ModuleRegistry(defaults: defaults)
        let layout = PageLayout(defaults: defaults)
        layout.setPageCount(pages)
        layout.rememberPage = true
        let store = PluginStore(registry: registry, defaults: defaults, directory: root.appending(path: suite),
                                safeMode: false, backend: .system)
        for index in 0..<count {
            let file = root.appending(path: "\(index).notchplugin")
            let review = try store.inspect(PluginPackage.read(file), filename: file.lastPathComponent)
            let id = "org.example.panel-probe-\(index)"
            check(review.receipt.info.id == id && !review.trusted)
            review.trusted = true
            try store.install(review)
            layout.setPageIndex(index * pages / count, forModuleID: id)
        }
        check(registry.enabledModules.count == count && registry.modules.allSatisfy { registry.isPlugin($0) })

        guard let screen = NSScreen.screens.first else { fatalError("需要图形桌面") }
        let outside = NSPoint(x: screen.frame.midX, y: screen.frame.minY + 10)
        let panel = NotchCoordinator(settings: settings, registry: registry, pageLayout: layout, pointerLocation: { outside })
        panel.start(monitorPointer: false)
        defer { panel.stop(); registry.shutdown() }
        let tag = "modules=\(count) pages=\(pages)"
        let focus = NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification).sink { _ in
            fatalError("采样窗口不应获取键盘焦点")
        }
        defer { focus.cancel() }

        func validate() -> Counters {
            let status = Counters(registry)
            let windows = NSApp.windows.filter { $0.isVisible }
            if panel.mode == .expanded {
                check(windows.count == 1 && windows[0].delegate is FileDropController && !windows[0].isKeyWindow && windows[0].ignoresMouseEvents)
                let onPage = layout.visibleModules(in: registry)
                // 内容区最多 420 pt，采样卡片连同标题和间距超过 210 pt。
                check(status.visible.isSubset(of: Set(onPage.prefix(2).map(\.id))))
                if let first = onPage.first { check(status.visible.contains(first.id)) }
            } else {
                check(panel.mode == .hidden && windows.isEmpty && status.visible.isEmpty)
            }
            return status
        }

        func sample(_ name: String) async throws {
            let before = validate()
            let start = Resources()
            try await Task.sleep(for: .seconds(seconds))
            let change = Resources().change(since: start)
            let after = validate()
            let ticks = after.updates - before.updates
            check(before.visible == after.visible && before.shows == after.shows && before.hides == after.hides)
            check(after.visible.isEmpty ? ticks == 0 : ticks >= after.visible.count)
            print("PASS PERF \(name) \(tag) limit_pt=\(Int(panel.session.contentLimit)) visible=\(after.visible.count) view_builds=\(after.views) updates=\(ticks) \(change)")
        }

        // $mode 由宿主在窗口库的过渡结束后发布。记录主线程请求返回与过渡完成两个时间点。
        func transition(_ target: PanelMode) async -> (request: Double, settled: Double) {
            let timeout = Task {
                try await Task.sleep(for: .seconds(8))
                fatalError("面板切换超时")
            }
            defer { timeout.cancel() }
            let start = ProcessInfo.processInfo.systemUptime
            if target == .expanded { panel.showPinned() } else { panel.hide() }
            let returned = ProcessInfo.processInfo.systemUptime
            for await mode in panel.$mode.values where mode == target { break }
            let end = ProcessInfo.processInfo.systemUptime
            check(panel.mode == target)
            _ = validate()
            return ((returned - start) * 1000, (end - start) * 1000)
        }

        _ = await transition(.expanded)
        try await sample("expanded")
        _ = await transition(.hidden)
        try await sample("hidden")

        if cycles > 0 {
            func cycle() async throws -> [Double] {
                let open = await transition(.expanded)
                layout.setCurrentPage((layout.currentPage + 1) % pages)
                try await Task.sleep(for: .milliseconds(300))
                _ = validate()
                let close = await transition(.hidden)
                return [open.request, open.settled, close.request, close.settled]
            }
            for _ in 0..<pages { _ = try await cycle() }
            let before = validate()
            let start = Resources()
            var midpoint = start
            var samples: [[Double]] = []
            for index in 1...cycles {
                samples.append(try await cycle())
                if index == (cycles + 1) / 2 { midpoint = Resources() }
            }
            let end = Resources()
            let after = validate()
            let shows = after.shows - before.shows, hides = after.hides - before.hides
            check(shows == hides && shows >= cycles * 2)
            print("PASS PERF cycles \(tag) n=\(cycles) warmup=\(pages) shows=\(shows) hides=\(hides) " +
                  "view_builds=\(after.views - before.views) \(end.change(since: start)) " + String(format: "mid_mib=%.2f", midpoint.rss))
            for (index, event) in ["open_request", "open_settled", "close_request", "close_settled"].enumerated() {
                let values = samples.map { $0[index] }.sorted()
                func rank(_ p: Int) -> Double { values[(cycles * p + 99) / 100 - 1] }
                print("PASS PERF \(event) \(tag) n=\(cycles) " + String(format: "p50_ms=%.3f p95_ms=%.3f", rank(50), rank(95)))
            }
        }

        for module in registry.enabledModules { registry.setEnabled(false, for: module) }
        check(registry.enabledModules.isEmpty)
        try await sample("disabled")
    }
}
