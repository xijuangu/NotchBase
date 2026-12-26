import AppKit
import Darwin

// The standard executable runs unchanged. A temporary identity prevents Finder handoff
// to an existing copy, and each sample has its own preferences and support directory.
private struct Scenario {
    let name: String
    let preferences: [String: Any]
    var mode: String? = nil
    var native: NativeWorkload? = nil
}

private let bundled = ["dev.notchbase.system-monitor", "dev.notchbase.file-shelf", "dev.notchbase.text-shelf",
                       "dev.notchbase.focus-timer", "dev.notchbase.quick-access",
                       "dev.notchbase.ai-quota", "dev.notchbase.calendar"]
private let emptyPreferences: [String: Any] = [
    "modules.removed": bundled,
    "settings.hoverMode": "off"
]

private let scenarios: [Scenario] = [
    .init(name: "empty", preferences: emptyPreferences),
    .init(name: "default", preferences: [:]),
    .init(name: "hidden", preferences: ["settings.hoverMode": "off"]),
    .init(name: "compact-1", preferences: ["settings.leading": "dev.notchbase.system-monitor", "settings.trailing": ""], mode: "compact"),
    .init(name: "compact-2", preferences: ["settings.leading": "dev.notchbase.system-monitor", "settings.trailing": "dev.notchbase.focus-timer"], mode: "compact"),
    .init(name: "expanded", preferences: [:], mode: "expanded")
]

private enum Failure: Error {
    case invalidApplication, invalidOptions, signing, launch, sampling, preferences(String), unexpectedWindow(String)
    case isolatedInstall, unexpectedModules(String)
}

private struct NativeWorkload {
    let count: Int
    let pages: Int
    let installer: URL
    var ids: [String] { (0..<count).map { "org.example.panel-probe-\($0)" } }

    func prepare(in home: URL, token: String, environment: [String: String]) throws -> [String: Any] {
        let fm = FileManager.default
        try fm.createDirectory(at: home.appendingPathComponent("Library/Application Support"), withIntermediateDirectories: true)
        try fm.createDirectory(at: home.appendingPathComponent("observations"), withIntermediateDirectories: false)
        let install = Process()
        install.executableURL = installer
        install.environment = environment
        install.arguments = [token, String(count), String(pages)]
        try install.run()
        install.waitUntilExit()
        guard install.terminationStatus == 0 else { throw Failure.isolatedInstall }
        let data = try Data(contentsOf: home.appendingPathComponent("native.plist"))
        guard var values = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              values["modules.order"] as? [String] == ids,
              values["pages.last"] as? Int == pages - 1,
              (values["pages.count"] as? Int ?? 1) == pages else { throw Failure.isolatedInstall }
        values["settings.leading"] = ids.first ?? ""
        values["settings.trailing"] = ""
        return values
    }

    struct Activity: Equatable {
        let visible: [String]
        let counters: [[Int]]
    }

    // Require reports from the measured process, independently of the seeded preferences.
    // The 160 pt probe plus its header and padding fits at most two rows in a 420 pt viewport.
    func activity(in home: URL, pid: pid_t, mode: String?) throws -> Activity {
        let folder = home.appendingPathComponent("observations")
        let files = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        guard Set(files) == Set(ids) else { throw Failure.unexpectedModules("activation set") }
        var visible: [String] = []
        var counters: [[Int]] = []
        for id in ids {
            let input = try Data(contentsOf: folder.appendingPathComponent(id))
            let values = try JSONDecoder().decode([Int].self, from: input)
            guard values.count == 6, values[5] == 1 else { throw Failure.unexpectedModules("cold-start compactNotices") }
            guard values[0] == Int(pid), values[1] == 1, values[2] == 0,
                  (0...1).contains(values[3] - values[4]) else { throw Failure.unexpectedModules(id) }
            if values[3] != values[4] { visible.append(id) }
            counters.append(values)
        }
        if mode == "compact" {
            guard visible == Array(ids.prefix(1)) else { throw Failure.unexpectedModules("compact") }
        } else {
            let page = ids.suffix(count / pages)
            guard visible.isEmpty == page.isEmpty, visible.count <= 2,
                  visible == Array(page.prefix(visible.count)) else { throw Failure.unexpectedModules("page \(pages)") }
        }
        return Activity(visible: visible, counters: counters)
    }
}

private struct Reading {
    let rss: Double
    let cpu: Double
    let wakeups: UInt64
    let time: TimeInterval

    init(_ process: Process) throws {
        var usage = rusage_info_v2()
        guard process.isRunning, withUnsafeMutablePointer(to: &usage, { ptr in
            ptr.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(process.processIdentifier, RUSAGE_INFO_V2, $0)
            }
        }) == 0 else { throw Failure.sampling }
        var scale = mach_timebase_info_data_t()
        mach_timebase_info(&scale)
        cpu = Double(usage.ri_user_time + usage.ri_system_time) * Double(scale.numer) / Double(scale.denom) / 1e6
        rss = Double(usage.ri_resident_size) / 1048576
        wakeups = usage.ri_interrupt_wkups
        time = ProcessInfo.processInfo.systemUptime
    }
}

private func panelHeight(_ pid: pid_t) -> Int {
    let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] ?? []
    return windows.compactMap { info -> Int? in
        guard info[kCGWindowOwnerPID as String] as? Int == Int(pid),
              let bounds = info[kCGWindowBounds as String] as? [String: Double],
              (bounds["Width"] ?? 0) > 70 else { return nil }
        return Int(bounds["Height"] ?? 0)
    }.max() ?? 0
}

private func run(_ scenario: Scenario, original: URL, seconds: TimeInterval, repeats: Int) throws {
    let fm = FileManager.default
    let token = UUID().uuidString
    let id = "dev.notchbase.probe." + token
    let home = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(id)
    let preferences = home.appendingPathComponent("Library/Preferences")
    try fm.createDirectory(at: home, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    defer { try? fm.removeItem(at: home) }
    try fm.createDirectory(at: preferences, withIntermediateDirectories: true)
    let app = home.appendingPathComponent("NotchBase.app")
    try fm.copyItem(at: original, to: app)
    let info = app.appendingPathComponent("Contents/Info.plist")
    guard var plist = try PropertyListSerialization.propertyList(from: Data(contentsOf: info), format: nil) as? [String: Any],
          plist["CFBundleIdentifier"] as? String == "dev.notchbase.app", plist["NotchBaseLocalBuild"] == nil else {
        throw Failure.invalidApplication
    }
    plist["CFBundleIdentifier"] = id
    try PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0).write(to: info)
    let sign = Process()
    sign.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
    sign.arguments = ["--force", "--sign", "-", app.path]
    try sign.run()
    sign.waitUntilExit()
    guard sign.terminationStatus == 0 else { throw Failure.signing }
    var environment = ProcessInfo.processInfo.environment
    environment["HOME"] = home.path
    environment["CFFIXED_USER_HOME"] = home.path
    environment["NOTCHBASE_FULL_APP_PROBE"] = nil
    var profile = scenario.preferences
    if let native = scenario.native {
        let installed = try native.prepare(in: home, token: token, environment: environment)
        profile.merge(installed) { _, value in value }
        environment["NOTCHBASE_FULL_APP_PROBE"] = token
    }
    // Sandboxed domains can use the temporary home, while cfprefsd may broker the domain
    // under the actual user. Seed both locations and require launch-time layout evidence.
    let domains = UserDefaults.standard
    guard domains.persistentDomain(forName: id) == nil else { throw Failure.preferences(scenario.name) }
    defer {
        domains.removePersistentDomain(forName: id)
        _ = domains.synchronize()
    }
    domains.setPersistentDomain(profile, forName: id)
    _ = domains.synchronize()
    let prefs = preferences.appendingPathComponent(id + ".plist")
    try PropertyListSerialization.data(fromPropertyList: profile, format: .binary, options: 0).write(to: prefs)
    let process = Process()
    process.executableURL = app.appendingPathComponent("Contents/MacOS/NotchBase")
    process.environment = environment
    process.arguments = scenario.mode.map { ["--show-panel=" + $0] } ?? []
    process.standardError = FileHandle.nullDevice
    try process.run()
    defer { if process.isRunning { process.terminate() }; process.waitUntilExit() }
    if scenario.native != nil {
        // The standard host verifies each package before it presents the first window.
        // Keep that startup time separate from the steady-state sample.
        let began = ProcessInfo.processInfo.systemUptime
        while process.isRunning && panelHeight(process.processIdentifier) == 0 {
            guard ProcessInfo.processInfo.systemUptime - began < 15 else {
                throw Failure.unexpectedWindow("launch timeout: " + scenario.name)
            }
            Thread.sleep(forTimeInterval: 0.05)
        }
        print("READY \(scenario.name) after_s=" + String(format: "%.2f", ProcessInfo.processInfo.systemUptime - began))
    }
    Thread.sleep(forTimeInterval: 2)
    guard process.isRunning else { throw Failure.launch }
    _ = domains.synchronize()
    let local = try? PropertyListSerialization.propertyList(from: Data(contentsOf: prefs), format: nil) as? [String: Any]
    let domainsAfterLaunch = [domains.persistentDomain(forName: id), local].compactMap { $0 }
    guard domainsAfterLaunch.contains(where: { values in
        let configured = values as NSDictionary
        let match = profile.allSatisfy { key, expected in
            (configured[key] as? NSObject)?.isEqual(expected) == true
        }
        let order = values["modules.order"] as? [String] ?? []
        return match && order == (scenario.native?.ids ?? (scenario.name == "empty" ? [] : bundled))
    }) else { throw Failure.preferences(scenario.name) }
    let panel = panelHeight(process.processIdentifier)
    guard (scenario.mode == nil && panel == 0) || (scenario.mode != nil && panel > 0) else {
        print("Unexpected window height \(panel) for \(scenario.name). Keep the pointer away from the top edge.")
        throw Failure.unexpectedWindow(scenario.name)
    }
    let activity = try scenario.native?.activity(in: home, pid: process.processIdentifier, mode: scenario.mode)
    var start = try Reading(process)
    for index in 1...repeats {
        Thread.sleep(forTimeInterval: seconds)
        let end = try Reading(process)
        let height = panelHeight(process.processIdentifier)
        guard height == panel else { throw Failure.unexpectedWindow("\(scenario.name): \(panel) -> \(height)") }
        if let native = scenario.native {
            let observed = try native.activity(in: home, pid: process.processIdentifier, mode: scenario.mode)
            guard observed == activity else { throw Failure.unexpectedModules("changed during sampling") }
        }
        let metrics = String(format: "%.2fs CPU %.2fms RSS %.1f -> %.1fMiB", end.time - start.time, end.cpu - start.cpu, start.rss, end.rss)
        let visible = activity.map { " visible=\($0.visible.count)" } ?? ""
        print("PERF \(scenario.name)\(visible) #\(index) \(metrics) interrupt-wakeups \(end.wakeups - start.wakeups) window-height \(panel)")
        start = end
    }
}

let args = CommandLine.arguments
guard (2...5).contains(args.count), let seconds = Double(args.count > 2 ? args[2] : "5"),
      seconds.isFinite, seconds >= 1, let repeats = Int(args.count > 3 ? args[3] : "1"), repeats > 0,
      args.count < 5 || args[4] == "native" || scenarios.contains(where: { $0.name == args[4] }) else {
    print("Usage: FullAppProbe <standard.app> [seconds] [repeats] [case|native]")
    exit(2)
}
do {
    let original = URL(fileURLWithPath: args[1])
    if args.count == 5 && args[4] == "native" {
        let installer = URL(fileURLWithPath: args[0]).deletingLastPathComponent().appendingPathComponent("NativeProfile")
        print("PERF native warmup=2s sample=\(seconds)s repeats=\(repeats) visible-refresh=500ms builtins=0 hover=off")
        for (count, pages) in [(0, 1), (1, 1), (6, 1), (10, 1), (10, 5), (12, 1)] {
            let native = NativeWorkload(count: count, pages: pages, installer: installer)
            for mode in ["compact", "expanded"] {
                let name = "native modules=\(count) pages=\(pages) state=\(mode)" + (mode == "expanded" ? " page=\(pages)" : "")
                let scenario = Scenario(name: name, preferences: emptyPreferences, mode: mode, native: native)
                try run(scenario, original: original, seconds: seconds, repeats: repeats)
            }
        }
    } else {
        for scenario in scenarios where args.count < 5 || args[4] == scenario.name {
            try run(scenario, original: original, seconds: seconds, repeats: repeats)
        }
    }
} catch {
    print("采样未完成 · \(error)")
    exit(1)
}
