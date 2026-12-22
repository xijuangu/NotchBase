import Foundation
import SwiftUI

/// These actions only use the public contracts of the separately built modules.
@MainActor enum InstalledExampleChecks {
    private final class Host: ModuleHost {
        var requests = 0
        func reveal(for duration: Duration) -> Bool { requests += 1; return true }
        func presentEditor(title: String, content: AnyView) -> Bool { false }
        func dismissEditor() {}
    }

    static func run(phase: String, registry: ModuleRegistry, layout: PageLayout,
                    install: (String, Int) async throws -> Void) async throws {
        let counter = "org.example.hydration", timer = "org.example.focus-lab"
        let status = "org.example.local-status", drop = "org.example.drop-count"
        func find(_ id: String) -> any NotchModule {
            guard let module = registry.enabledModules.first(where: { $0.id == id }) else { fatalError(id) }
            precondition(layout.pageIndex(forModuleID: id) == 1 && registry.isPlugin(module))
            return module
        }
        func actions(_ id: String) -> [ModuleAction] {
            (find(id) as! any ModuleActionProviding).moduleActions
        }
        func press(_ id: String, _ action: String) {
            guard let entry = actions(id).first(where: { $0.id == action }) else { fatalError(action) }
            entry.action()
        }
        func checkCups(_ count: Int) {
            precondition(actions(counter).first?.title == "喝水 +1（当前 \(count) 杯）",
                         "计数不匹配 \(actions(counter).map(\.title))")
        }
        switch phase {
        case "examples-first":
            layout.setPageCount(2)
            try await install(counter + "-1.0.0", 1)
            try await install(status + "-1.0.0", 1)
            try await install(drop + "-1.0.0", 1)
            checkCups(0)
            for _ in 0..<3 { press(counter, "add") }
            checkCups(3)
            precondition(actions(counter).count == 1)
            ModuleSettingsStore(timer, initial: 1500, defaults: .standard).save(15)
            try await install(timer + "-1.0.0", 1)
            let module = find(timer)
            precondition(module.makeCompactTrailingView() != nil)
            _ = module.makeExpandedView()
            _ = (module as! any ConfigurableModule).makeSettingsView()
            press(timer, "start")
            precondition(actions(timer).first?.id == "pause")
        case "examples-update":
            checkCups(3)
            let original = find(counter)
            registry.setEnabled(false, for: original)
            registry.setEnabled(true, for: original)
            checkCups(3)
            try await install(counter + "-1.1.0", 0)
            checkCups(3)
            press(counter, "add")
            checkCups(4)
            press(counter, "undo")
            checkCups(3)
            precondition(actions(counter).count == 1)
            precondition(actions(timer).first?.id == "start", "重开只保留所选时长")
            let host = Host()
            (find(timer) as! any HostedModule).connect(to: host)
            registry.present([timer])
            press(timer, "start")
            press(timer, "pause")
            press(timer, "resume")
            registry.present([])
            let start = ContinuousClock.now
            while host.requests == 0 && start.duration(to: .now) < .seconds(22) {
                try await Task.sleep(for: .milliseconds(150))
            }
            precondition(host.requests == 1 && start.duration(to: .now) >= .seconds(14))
            registry.present([timer])
            precondition(actions(timer).first?.title == "再来一次" && host.requests == 1)
            press(timer, "reset")
            checkCups(3)
        case "examples-reopen":
            checkCups(3)
            precondition(actions(timer).first?.id == "start")
        default: fatalError(phase)
        }
        let target = find(drop)
        _ = target.makeExpandedView()
        precondition((target as! any TextDropReceiving).receiveText("月🌙"))
        precondition((target as! any FileDropReceiving).receiveFiles([FileManager.default.temporaryDirectory]))
        press(drop, "clear")
        let local = find(status)
        precondition(local.makeCompactLeadingView() != nil)
        _ = local.makeExpandedView()
        _ = (local as! any ConfigurableModule).makeSettingsView()
        registry.present([status])
        registry.present([])
        _ = UserDefaults.standard.synchronize()
    }
}
