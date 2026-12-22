import NotchBaseSDK
import SwiftUI

/// Test a real imported module using only public SDK callbacks.
@MainActor
final class HydrationModule: ConfigurableModule {
    let id = "org.example.hydration"
    let title = "喝水计数"
    let icon = "drop.fill"
    private let marker = ProcessInfo.processInfo.environment["PROBE_MARKER"]!
    private let compact = ProcessInfo.processInfo.environment["PROBE_COMPACT"] ?? "leading"
    private var log: [String] = []

    init() {
        let env = ProcessInfo.processInfo.environment
        if env["PROBE_QUIT"] == "1" { exit(0) }
        let home = env["HOME"]!
        precondition(home == env["CFFIXED_USER_HOME"] && home != env["ORIGINAL_HOME"])
        precondition(URL(fileURLWithPath: home).resolvingSymlinksInPath().path ==
                     URL(fileURLWithPath: NSHomeDirectory()).resolvingSymlinksInPath().path)
        record(home)
        let domain = ProcessInfo.processInfo.processName
        precondition(domain.hasPrefix("NotchBasePreview-"))
        precondition(UserDefaults.standard.object(forKey: "preview-canary") == nil)
        UserDefaults.standard.set(true, forKey: "preview-canary")
        precondition(UserDefaults.standard.synchronize())
        record(domain)
        if env["PROBE_WINDOW"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [self] in
                guard let window = NSApp.windows.first(where: { $0.isVisible && $0.title.contains(title) })
                else { exit(2) }
                record("window")
                window.performClose(nil)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 6) { exit(3) }
        }
    }

    private func record(_ event: String) {
        log.append(event)
        try! log.joined(separator: "\n").write(toFile: marker, atomically: true, encoding: .utf8)
    }

    func activationDidChange(isActive: Bool) { record(isActive ? "enabled" : "disabled") }
    func panelVisibilityDidChange(isVisible: Bool) { record(isVisible ? "shown" : "hidden") }
    func makeExpandedView() -> AnyView { record("expanded"); return AnyView(Text("Full")) }
    func makeCompactLeadingView() -> AnyView? {
        record("compact")
        return compact == "leading" || compact == "both" ? AnyView(Text("8")) : nil
    }
    func makeCompactTrailingView() -> AnyView? {
        return compact == "trailing" || compact == "both" ? AnyView(Text("9")) : nil
    }
    func makeSettingsView() -> AnyView { record("settings"); return AnyView(Text("Goal")) }
    func restoreDefaults() {}
}
