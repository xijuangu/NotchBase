import AppKit

/// 启动标准版的隔离副本。只换应用标识，保留原来的可执行文件、启动入口与插件加载流程。
@MainActor
enum InstalledAppChecks {
    static func launch(root: URL, plugins: PluginStore, expected: [String]) async throws {
        let original = URL(filePath: "build/NotchBase.app", directoryHint: .isDirectory)
        let fm = FileManager.default
        guard fm.fileExists(atPath: original.path) else {
            print("未找到标准版，跳过完整应用加载检查。")
            return
        }
        let token = "dev.notchbase.check." + UUID().uuidString
        let home = root.appending(path: token, directoryHint: .isDirectory)
        let support = home.appending(path: "Library/Application Support/NotchBase")
        let preferences = home.appending(path: "Library/Preferences")
        try fm.createDirectory(at: home, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: home) }
        try fm.createDirectory(at: support, withIntermediateDirectories: true)
        try fm.createDirectory(at: preferences, withIntermediateDirectories: true)
        try fm.copyItem(at: root.appending(path: "plugins"), to: support.appending(path: "Plugins"))
        let app = home.appending(path: "NotchBase.app")
        try fm.copyItem(at: original, to: app)
        let info = app.appending(path: "Contents/Info.plist")
        guard var plist = try PropertyListSerialization.propertyList(from: Data(contentsOf: info), format: nil) as? [String: Any],
              plist["CFBundleIdentifier"] as? String == "dev.notchbase.app", plist["NotchBaseLocalBuild"] == nil
        else { fatalError("请选择标准版应用") }
        plist["CFBundleIdentifier"] = token
        try PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0).write(to: info)
        let sign = try Process.run(URL(filePath: "/usr/bin/codesign"), arguments: ["--force", "--sign", "-", app.path])
        sign.waitUntilExit()
        precondition(sign.terminationStatus == 0)

        // 仅使用本次验收的合成数据。临时应用和常规实例使用不同的偏好域。
        let defaults = UserDefaults.standard
        var values = defaults.dictionaryRepresentation().filter { $0.key.hasPrefix("modules.") || $0.key.hasPrefix("pages.") }
        values["pages.remember"] = true
        values["pages.last"] = 1
        values["settings.hoverMode"] = "off"
        precondition(defaults.persistentDomain(forName: token) == nil && plugins.installedIDs == Set(expected))
        defer { defaults.removePersistentDomain(forName: token); _ = defaults.synchronize() }
        defaults.setPersistentDomain(values, forName: token)
        precondition(defaults.synchronize())
        try PropertyListSerialization.data(fromPropertyList: values, format: .binary, options: 0)
            .write(to: preferences.appending(path: token + ".plist"))
        let trace = home.appending(path: "loaded.log")
        try Data().write(to: trace)
        let log = try FileHandle(forWritingTo: trace)
        defer { try? log.close() }
        let process = Process()
        process.executableURL = app.appending(path: "Contents/MacOS/NotchBase")
        var env = ProcessInfo.processInfo.environment
        env["HOME"] = home.path
        env["CFFIXED_USER_HOME"] = home.path
        env["DYLD_PRINT_LIBRARIES"] = "1"
        process.environment = env
        process.arguments = ["--show-panel=expanded"]
        process.standardError = log
        try process.run()
        defer { if process.isRunning { process.terminate() }; process.waitUntilExit() }
        let images = Set(expected.map { plugins.installed($0)!.info.sha256 + ".dylib" })
        let deadline = ContinuousClock.now + .seconds(20)
        while process.isRunning && .now < deadline {
            try await Task.sleep(for: .milliseconds(100))
            let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] ?? []
            let shown = windows.contains { item in
                let bounds = item[kCGWindowBounds as String] as? [String: Double]
                return item[kCGWindowOwnerPID as String] as? Int == Int(process.processIdentifier)
                    && (bounds?["Width"] ?? 0) > 250 && (bounds?["Height"] ?? 0) > 100
            }
            guard shown else { continue }
            let lines = try String(contentsOf: trace, encoding: .utf8)
            let modules = lines.split(whereSeparator: \.isNewline).compactMap { line -> String? in
                guard let name = line.split(separator: "/").last, name.count == 70,
                      name.hasSuffix(".dylib"), name.prefix(64).allSatisfy(\.isHexDigit) else { return nil }
                return String(name)
            }
            if Set(modules) == images {
                print("PASS 标准应用 · 展开面板，加载已批准的 \(images.count) 个独立模块")
                return
            }
        }
        throw PluginIssue("标准版未能在隔离目录展开面板并加载预期的独立包。")
    }
}
