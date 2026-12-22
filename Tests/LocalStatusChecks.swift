import Darwin
import NotchBaseSDK
import SwiftUI

@main @MainActor
enum LocalStatusChecks {
    private struct Contract: Decodable {
        let name: String
        let json: String
        let expected: String
    }

    static func main() async throws {
        let path = CommandLine.arguments.dropFirst().first ?? "Tests/Contracts/local-status.json"
        let data = try Data(contentsOf: URL(fileURLWithPath: path))
        let cases = try JSONDecoder().decode([Contract].self, from: data)
        let now = try Date("2026-12-20T12:00:00Z", strategy: .iso8601)
        precondition(!cases.isEmpty)
        for sample in cases {
            let document = try? StatusDocument.parse(Data(sample.json.utf8))
            let result = document.map { $0.expired(at: now) ? "expired" : "valid" } ?? "invalid"
            precondition(result == sample.expected, "\(sample.name) returned \(result)")
        }
        let rootJSON = cases.first { $0.name == "zero" }!.json
        for invalid in ["\"percent\":0,\"percent\":36", "\"percent\":0.0", "\"percent\":0e2",
                        "\"percent\":0,\"status\":null", "\"percent\":0,"] {
            let source = rootJSON.replacingOccurrences(of: "\"percent\":0", with: invalid)
            precondition((try? StatusDocument.parse(Data(source.utf8))) == nil)
        }
        print("PASS LocalStatus · \(cases.count) shared data contracts, duplicates and numeric form")
        // /var and /tmp are symbolic links on macOS. Test the real directory.
        guard let path = realpath(NSTemporaryDirectory(), nil) else { fatalError("Missing temporary folder") }
        defer { free(path) }
        let root = URL(fileURLWithPath: String(cString: path), isDirectory: true)
            .appending(path: UUID().uuidString, directoryHint: .isDirectory)
        let fm = FileManager.default
        try fm.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: root) }
        let file = root.appending(path: "余额 check.json")
        let quota = Data(cases.first { $0.name == "quota" }!.json.utf8)
        func reject(_ file: URL, _ expected: StatusIssue) {
            do { _ = try StatusDocument.read(file); fatalError("unexpectedly accepted \(expected)") }
            catch { precondition(error == expected, "\(error) expected \(expected)") }
        }
        reject(file, .missing)
        reject(URL(string: "https://example.invalid/value.json")!, .localOnly)
        reject(URL(string: "file://example.invalid/share/value.json")!, .localOnly)
        reject(root.appending(path: "notes.txt"), .localOnly)
        let exact = quota + Data(repeating: 32, count: 65536 - quota.count)
        try exact.write(to: file)
        let snapshot = try StatusDocument.read(file)
        precondition(snapshot.items.first?.percent == 36 && snapshot.items.last?.value == "18:00")
        let alias = root.appending(path: "redirect.json")
        try fm.createSymbolicLink(at: alias, withDestinationURL: file)
        reject(alias, .localOnly)
        let parent = root.appending(path: "redirect")
        try fm.createSymbolicLink(at: parent, withDestinationURL: root)
        reject(parent.appending(path: "余额 check.json"), .localOnly)
        try (exact + Data([32])).write(to: file)
        reject(file, .tooLarge)
        try fm.removeItem(at: file)
        precondition(mkfifo(file.path, 0o600) == 0)
        reject(file, .localOnly)
        try fm.removeItem(at: file)
        try fm.createDirectory(at: file, withIntermediateDirectories: false)
        reject(file, .localOnly)
        try fm.removeItem(at: file)
        print("PASS LocalStatus · size limit, missing file, network URL, symlinks, FIFO and directory")

        let suite = "dev.notchbase.status-test.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = LocalStatusModule(defaults: defaults, interval: .milliseconds(60))
        let module: any ConfigurableModule = model
        module.activationDidChange(isActive: true)
        module.panelVisibilityDidChange(isVisible: true)
        precondition(module.makeCompactLeadingView() != nil)
        _ = module.makeSettingsView()
        precondition(model.source == nil && model.reading.document == nil)
        func eventually(_ message: String, _ condition: () -> Bool) async throws {
            let end = ContinuousClock.now + .seconds(3)
            while !condition(), ContinuousClock.now < end { try await Task.sleep(for: .milliseconds(10)) }
            precondition(condition(), message)
        }
        try quota.write(to: file)
        model.select(file)
        try await eventually("quota selected") { model.reading.document == snapshot }
        model.select(nil)
        precondition(model.source == file && model.reading.document == snapshot)
        let reopened = LocalStatusModule(defaults: defaults)
        precondition(reopened.source == file && reopened.reading.document == nil)
        try Data("{}".utf8).write(to: file, options: .atomic)
        model.refresh()
        try await eventually("malformed update retains the good snapshot") {
            model.reading.issue == .invalid && model.reading.document == snapshot
        }
        try fm.removeItem(at: file)
        try await eventually("missing is distinct") { model.reading.issue == .missing }
        precondition(model.reading.document == snapshot)
        precondition(model.reading.notice?.contains("上次") == true)
        let zero = Data(cases.first { $0.name == "zero" }!.json.utf8)
        try zero.write(to: file)
        try await eventually("real zero after recovery") {
            model.reading.issue == nil && model.reading.document?.items.first?.percent == 0
        }
        precondition(model.reading.notice == nil)
        _ = NSApplication.shared
        let size = NSHostingView(rootView: module.makeExpandedView().frame(width: 352)).fittingSize
        precondition(size.height > 20 && size.width <= 353)
        model.panelVisibilityDidChange(isVisible: false)
        try quota.write(to: file, options: .atomic)
        try await Task.sleep(for: .milliseconds(220))
        precondition(model.reading.document?.items.first?.percent == 0)
        // A selection made from settings while hidden reads once and then idles.
        let expired = root.appending(path: "expired.json")
        let old = #"{"title":"额度","updatedAt":"2001-01-01T00:00:00Z","expiresAt":"2001-01-02T00:00:00Z","items":[{"label":"余量","percent":42}]}"#
        try Data(old.utf8).write(to: expired)
        model.select(expired)
        try await eventually("manual selection from settings") {
            model.reading.expired && model.reading.notice?.contains("过期") == true
        }
        try quota.write(to: expired, options: .atomic)
        try await Task.sleep(for: .milliseconds(180))
        precondition(model.reading.expired)
        model.panelVisibilityDidChange(isVisible: true)
        try await eventually("resume") { model.reading.document == snapshot && !model.reading.expired }

        let other = root.appending(path: "other.json")
        model.refresh()
        model.select(other)
        precondition(model.reading.document == nil)
        try await eventually("new source cannot show previous contents") {
            model.reading.issue == .missing && model.reading.document == nil
        }
        let services = Data(cases.first { $0.name == "one service down" }!.json.utf8)
        try services.write(to: other)
        try await eventually("partial service failure") {
            model.reading.document?.items.last?.status == .error && model.reading.document?.items.first?.value == "运行正常"
        }
        precondition(model.reading.alert == .error)
        model.refresh()
        model.activationDidChange(isActive: false)
        try await Task.sleep(for: .milliseconds(180))
        precondition(model.reading.document == nil && model.source == other)
        model.activationDidChange(isActive: true)
        model.panelVisibilityDidChange(isVisible: true)
        model.restoreDefaults()
        try await Task.sleep(for: .milliseconds(180))
        precondition(model.reading.document == nil && model.source == nil)
        precondition(LocalStatusModule(defaults: defaults).source == nil)
        model.activationDidChange(isActive: false)
        print("PASS LocalStatus · source, cancellation, retention, recovery, visibility, change and disable")
    }
}
