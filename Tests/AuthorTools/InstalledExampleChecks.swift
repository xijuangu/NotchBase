import AppKit
import SwiftUI

/// These actions only use the public contracts of the separately built modules.
@MainActor enum InstalledExampleChecks {
    private final class Host: ModuleHost {
        var requests = 0
        func reveal(for duration: Duration) -> Bool { requests += 1; return true }
        func presentEditor(title: String, content: AnyView) -> Bool { false }
        func dismissEditor() {}
    }

    private static func checkDrops(_ target: any NotchModule, registry: ModuleRegistry, layout: PageLayout) throws {
        NSApplication.shared.setActivationPolicy(.prohibited)
        let panel = NSPanel(contentRect: CGRect(x: 0, y: 0, width: 352, height: 140),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        let session = PanelSession()
        var results: [String?] = []
        let handler = FileDropController(session: session,
            resolve: { FileTransfer.receiver(in: registry, layout: layout) },
            resolveText: { FileTransfer.textReceiver(in: registry, layout: layout) },
            onEnd: { results.append($0) })
        layout.reveal(target.id)
        handler.attach(to: panel, rect: panel.frame)
        let sender = TestDrag()
        sender.draggingDestinationWindow = panel
        let board = sender.draggingPasteboard
        defer {
            board.releaseGlobally()
            handler.attach(to: nil, rect: nil)
            panel.close()
        }

        // 与同一进程渲染的文字比较，避免依赖外部模块的内部属性或固定截图。
        let card = target.makeExpandedView()
        func expect(_ text: String) {
            guard let actual = ImageRenderer(content: card).cgImage,
                  let expected = ImageRenderer(content: Text(verbatim: text)).cgImage,
                  actual.width == expected.width, actual.height == expected.height,
                  let pixels = actual.dataProvider?.data, let label = expected.dataProvider?.data,
                  pixels as Data == label as Data else { fatalError("投放计数应显示「\(text)」") }
        }
        func enter() {
            sender.draggingSequenceNumber += 1
            guard handler.draggingEntered(sender) == .copy, handler.targetID == target.id,
                  session.dropPrompt?.title == "投放计数" else {
                fatalError("应投放到「投放计数」，实际提示「\(session.dropPrompt?.title ?? "无")」")
            }
        }
        func deliver() {
            guard handler.prepareForDragOperation(sender), handler.performDragOperation(sender),
                  session.dropPrompt == nil, results.last == target.id else { fatalError("投放计数未收到投放") }
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let files = ["one.txt", "two.txt"].map { directory.appendingPathComponent($0) }
        for file in files { try Data().write(to: file) }
        expect("拖入文件或文字")
        precondition(board.writeObjects(files as [NSURL]))
        enter()
        deliver()
        expect("2 个文件或文件夹")

        board.clearContents()
        precondition(board.setString("月🌙e\u{301}", forType: .string))
        enter()
        handler.draggingExited(sender)
        handler.draggingEnded(sender)
        guard session.dropPrompt == nil, !handler.isActive, results == [target.id, nil],
              !handler.performDragOperation(sender) else { fatalError("移出后仍能投放或提示未取消") }
        expect("2 个文件或文件夹")

        enter()
        deliver()
        expect("3 个字符")

        let runtime = ModuleRuntime(registry: registry, editor: ModuleEditor()) { _, _, _ in false }
        runtime.connect()
        guard let clear = runtime.groups.flatMap(\.entries).first(where: {
            $0.key.moduleID == target.id && $0.key.actionID == "clear"
        }), clear.title == "清除结果", runtime.perform(clear.key) else { fatalError("无法执行「清除结果」") }
        expect("拖入文件或文字")
        print("PASS DropCount · 指定目标、文件计数、取消、文字计数与清除结果")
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
        try checkDrops(find(drop), registry: registry, layout: layout)
        let local = find(status)
        precondition(local.makeCompactLeadingView() != nil)
        _ = local.makeExpandedView()
        _ = (local as! any ConfigurableModule).makeSettingsView()
        registry.present([status])
        registry.present([])
        _ = UserDefaults.standard.synchronize()
    }
}
