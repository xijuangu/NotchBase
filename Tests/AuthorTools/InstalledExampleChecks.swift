import AppKit
import SwiftUI
#if WITH_NOTICES
import NotchBaseSDK
#endif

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

    #if WITH_NOTICES
    #if !QUOTA_BASELINE
    private static func checkTransfer(_ transfer: any NotchModule, card: NSView, editor: ModuleEditor,
                                      notices: NoticeQueue, registry: ModuleRegistry, layout: PageLayout) async {
        guard let settings = transfer as? any ConfigurableModule else { fatalError("传输助手缺少模块设置") }
        registry.present([transfer.id], page: [transfer.id])
        let panel = NSPanel(contentRect: CGRect(origin: .zero, size: card.fittingSize),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.alphaValue = 0
        panel.contentView = card
        panel.orderFront(nil)
        defer {
            panel.close()
            registry.present([])
            settings.restoreDefaults()
        }
        // 只给本进程的卡片和设置窗口发送事件。
        func click(_ x: CGFloat, _ y: CGFloat = 15, in target: NSWindow? = nil) {
            let window = target ?? panel
            window.displayIfNeeded()
            let number = window.windowNumber
            @Sendable func event(_ type: NSEvent.EventType) -> NSEvent {
                NSEvent.mouseEvent(with: type, location: CGPoint(x: x, y: y), modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: number,
                    context: nil, eventNumber: 1, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0)!
            }
            // 原生按钮会在按下时同步等待松开。只有进入跟踪循环才排队，其余控件直接接收松开。
            let release = Timer(timeInterval: 0.01, repeats: false) { _ in
                MainActor.assumeIsolated { window.postEvent(event(.leftMouseUp), atStart: true) }
            }
            RunLoop.main.add(release, forMode: .eventTracking)
            window.sendEvent(event(.leftMouseDown))
            if release.isValid {
                release.invalidate()
                window.sendEvent(event(.leftMouseUp))
            }
        }
        click(36)
        guard let form = NSApp.windows.first(where: { $0.isVisible && $0.title == transfer.title + "设置" }),
              let content = form.contentView else { fatalError("卡片未打开传输设置") }
        form.alphaValue = 0
        try? await Task.sleep(for: .milliseconds(200))
        func switches(_ view: NSView) -> [NSSwitch] {
            if let toggle = view as? NSSwitch { return [toggle] }
            return view.subviews.flatMap(switches)
        }
        let controls = switches(content)
        precondition(controls.count == 1 && controls[0].state == .on, "传输设置应允许显示文件大小")
        controls[0].performClick(nil)
        click(form.contentLayoutRect.maxX - 45, 32, in: form) // 「完成」
        let deadline = ContinuousClock.now + .seconds(2)
        while editor.isEditing && .now < deadline { try? await Task.sleep(for: .milliseconds(20)) }
        precondition(!form.isVisible && !editor.isEditing, "点击「完成」应关闭传输设置")
        click(150)
        guard let progress = notices.current else { fatalError("模拟下载未产生进度") }
        precondition(progress.kind == .progress && progress.notice.right?.value == "68%")
        click(232)
        precondition(notices.current?.id == progress.id && notices.current?.notice.right?.value == "90%")
        precondition(notices.recent.isEmpty)
        click(316)
        precondition(notices.consume(progress.id))
        guard let result = notices.current, result.kind == .result, result.source == transfer.id,
              result.notice.accessibilityLabel == "下载完成", notices.recent.first?.id == result.id,
              notices.unreadCount == 1 else { fatalError("完成提醒应使用修改后的设置，并产生一条未读记录") }
        layout.revealPage(0)
        notices.openRecord(result.id)
        layout.reveal(result.source)
        precondition(notices.current == nil && notices.unreadCount == 0 && layout.currentPage == 1)
        print("PASS Transfer · 卡片打开设置、点击完成关闭、进度更新、完成提醒与来源页")
    }
    #endif

    private static func checkModernModules(_ transfer: any NotchModule, probe: any NotchModule,
                                           registry: ModuleRegistry, layout: PageLayout) async {
        var now: TimeInterval = 0
        let notices = NoticeQueue(now: { now })
        let editor = ModuleEditor()
        #if QUOTA_BASELINE
        let runtime = ModuleRuntime(registry: registry, editor: editor, notices: notices) { _, _, _ in false }
        #else
        let runtime = ModuleRuntime(registry: registry, editor: editor, notices: notices, settingsView: { module, content in
            AnyView(ModuleSettingsSheet(module: module, editorContent: content))
        }) { _, _, _ in false }
        #endif
        runtime.connect()
        guard let provider = transfer as? any ModuleLayoutProviding,
              transfer is any CompactNoticeProviding, probe is any CompactNoticeProviding,
              let announce = runtime.groups.flatMap(\.entries).first(where: {
                  $0.key.moduleID == probe.id && $0.key.actionID == "announce"
              }) else { fatalError("原生示例缺少布局或提醒入口") }
        for width: CGFloat in [354, 480, 560, 420] {
            let limit = width == 560 ? 600 : width
            let bounds = ModuleSpace(surface: .card, available: CGSize(width: limit, height: 460))
            precondition(provider.idealSize(in: bounds) == ModuleSize(width: 560, height: 128))
            let actual = CGSize(width: width, height: width < 440 ? 145 : 128)
            provider.layoutDidChange(.init(space: bounds, size: actual))
            let card = NSHostingView(rootView: transfer.makeExpandedView().frame(width: width))
            precondition(card.fittingSize == actual, "安装后卡片按实际分配重排")
            #if !QUOTA_BASELINE
            if width == 354 {
                await checkTransfer(transfer, card: card, editor: editor, notices: notices, registry: registry, layout: layout)
            }
            #endif
        }
        let row = ModuleCompactLayout.resolve(provider: provider, surface: .indicator, noticeID: nil,
            available: CGSize(width: 101, height: 21), split: true, left: CGSize(width: 16, height: 16), right: nil, spacing: 0)
        row.deliver(to: provider)
        precondition(row.left == CGSize(width: 98, height: 18) && transfer.makeCompactLeadingView() != nil)
        _ = probe.makeExpandedView()
        precondition(runtime.perform(announce.key))
        var seen = Set<UUID>()
        let labels = ["构建完成", "构建完成", "已生成，双端安装包", "下载，100%", "下载完成，182 MB",
                      "🧑🏽‍💻 NotchBase 的 Windows 和 macOS 安装包已经构建完成，可以开始验收了。"]
        for (index, label) in labels.enumerated() {
            guard let event = notices.current else { fatalError("缺少第 \(index + 1) 条通知") }
            precondition(event.source == probe.id && seen.insert(event.id).inserted)
            precondition(event.notice.accessibilityLabel == label)
            if index == 0 { precondition(event.notice.left == nil) }
            if index == 1 { precondition(event.notice.right == nil) }
            if index == 3 { precondition(event.notice.right?.progress == 1) }
            notices.readable(event.id)
            #if QUOTA_BASELINE
            now += 3
            #else
            now += event.kind == .result ? 6 : 3
            #endif
            notices.tick()
        }
        precondition(notices.current == nil && runtime.perform(announce.key))
        registry.setEnabled(false, for: probe)
        precondition(notices.current == nil && !runtime.perform(announce.key))
        registry.setEnabled(true, for: probe)
        precondition(!runtime.perform(announce.key))
        print("PASS Transfer / NoticeProbe · 独立安装、尺寸重排、六条连续事件、停用撤回与过期操作")
    }
    #endif

    static func run(phase: String, registry: ModuleRegistry, layout: PageLayout,
                    install: (String, Int) async throws -> Void) async throws {
        // 首次安装的六个包各有 10 秒预览时间。独立进程另留 30 秒给加载和界面操作。
        let timeout = DispatchWorkItem { @Sendable in
            FileHandle.standardError.write(Data("外装示例操作超时 · \(phase)\n".utf8))
            exit(1)
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + 90, execute: timeout)
        defer { timeout.cancel() }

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
            #if WITH_NOTICES
            try await install("org.example.transfer-1.1.0", 1)
            try await install("org.example.notice-probe-1.0.0", 1)
            #endif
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
        #if WITH_NOTICES
        await checkModernModules(find("org.example.transfer"), probe: find("org.example.notice-probe"),
                                 registry: registry, layout: layout)
        #endif
        let local = find(status)
        precondition(local.makeCompactLeadingView() != nil)
        _ = local.makeExpandedView()
        _ = (local as! any ConfigurableModule).makeSettingsView()
        registry.present([status])
        registry.present([])
        _ = UserDefaults.standard.synchronize()
    }
}
