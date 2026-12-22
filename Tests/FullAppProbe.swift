import AppKit
import Darwin

// The standard executable runs unchanged. A temporary identity prevents Finder handoff
// to an existing copy, and each sample has its own preferences and support directory.
private struct Scenario {
    let name: String
    let preferences: [String: Any]
    var mode: String? = nil
}

private let scenarios: [Scenario] = [
    .init(name: "empty", preferences: [
        "modules.removed": ["system-monitor", "file-shelf", "text-shelf", "focus-timer", "quick-access", "calendar"],
        "settings.hoverMode": "off"
    ]),
    .init(name: "default", preferences: [:]),
    .init(name: "hidden", preferences: ["settings.hoverMode": "off"]),
    .init(name: "compact-1", preferences: ["settings.leading": "system-monitor", "settings.trailing": ""], mode: "compact"),
    .init(name: "compact-2", preferences: ["settings.leading": "system-monitor", "settings.trailing": "focus-timer"], mode: "compact"),
    .init(name: "expanded", preferences: [:], mode: "expanded")
]

private enum Failure: Error { case invalidApplication, invalidOptions, signing, launch, sampling, preferences(String), unexpectedWindow(String) }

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
    let id = "dev.notchbase.probe.\(UUID().uuidString)"
    let home = fm.temporaryDirectory.appendingPathComponent(id)
    let preferences = home.appendingPathComponent("Library/Preferences")
    try fm.createDirectory(at: preferences, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: home) }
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
    // Sandboxed domains can use the temporary home, while cfprefsd may broker the domain
    // under the actual user. Seed both locations and require launch-time layout evidence.
    let domains = UserDefaults.standard
    guard domains.persistentDomain(forName: id) == nil else { throw Failure.preferences(scenario.name) }
    defer {
        domains.removePersistentDomain(forName: id)
        _ = domains.synchronize()
    }
    domains.setPersistentDomain(scenario.preferences, forName: id)
    _ = domains.synchronize()
    let prefs = preferences.appendingPathComponent(id + ".plist")
    try PropertyListSerialization.data(fromPropertyList: scenario.preferences, format: .binary, options: 0).write(to: prefs)
    let process = Process()
    process.executableURL = app.appendingPathComponent("Contents/MacOS/NotchBase")
    process.environment = ProcessInfo.processInfo.environment.merging(["HOME": home.path, "CFFIXED_USER_HOME": home.path]) { _, v in v }
    process.arguments = scenario.mode.map { ["--show-panel=" + $0] } ?? []
    process.standardError = FileHandle.nullDevice
    try process.run()
    defer { if process.isRunning { process.terminate() }; process.waitUntilExit() }
    Thread.sleep(forTimeInterval: 2)
    guard process.isRunning else { throw Failure.launch }
    _ = domains.synchronize()
    let local = try? PropertyListSerialization.propertyList(from: Data(contentsOf: prefs), format: nil) as? [String: Any]
    let domainsAfterLaunch = [domains.persistentDomain(forName: id), local].compactMap { $0 }
    guard domainsAfterLaunch.contains(where: { values in
        let configured = values as NSDictionary
        let match = scenario.preferences.allSatisfy { key, expected in
            (configured[key] as? NSObject)?.isEqual(expected) == true
        }
        let count = (values["modules.order"] as? [String])?.count ?? 0
        return match && count == (scenario.name == "empty" ? 0 : 6)
    }) else { throw Failure.preferences(scenario.name) }
    let panel = panelHeight(process.processIdentifier)
    guard (scenario.mode == nil && panel == 0) || (scenario.mode != nil && panel > 0) else {
        print("Unexpected window height \(panel) for \(scenario.name). Keep the pointer away from the top edge.")
        throw Failure.unexpectedWindow(scenario.name)
    }
    var start = try Reading(process)
    for index in 1...repeats {
        Thread.sleep(forTimeInterval: seconds)
        let end = try Reading(process)
        guard panelHeight(process.processIdentifier) == panel else { throw Failure.unexpectedWindow(scenario.name) }
        let metrics = String(format: "%.2fs CPU %.2fms RSS %.1f -> %.1fMiB", end.time - start.time, end.cpu - start.cpu, start.rss, end.rss)
        print("PERF \(scenario.name) #\(index) \(metrics) interrupt-wakeups \(end.wakeups - start.wakeups) window-height \(panel)")
        start = end
    }
}

let args = CommandLine.arguments
guard (2...5).contains(args.count), let seconds = Double(args.count > 2 ? args[2] : "5"),
      seconds.isFinite, seconds >= 1, let repeats = Int(args.count > 3 ? args[3] : "1"), repeats > 0,
      args.count < 5 || scenarios.contains(where: { $0.name == args[4] }) else {
    print("Usage: FullAppProbe <standard.app> [seconds] [repeats] [case]")
    exit(2)
}
for scenario in scenarios where args.count < 5 || args[4] == scenario.name {
    try run(scenario, original: URL(fileURLWithPath: args[1]), seconds: seconds, repeats: repeats)
}
