import NotchBaseSDK
import SwiftUI

/// 从解压的开发包构建，在标准版的安装器和编辑窗口中验收。模块源码不参与宿主编译。
@MainActor
enum InstalledDraftChecks {
    private static let id = "org.example.draft"
    private static let text = "明天下午整理两张照片"

    private static func wait(_ message: String, until ready: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(3)
        while !ready() && .now < deadline { try await Task.sleep(for: .milliseconds(15)) }
        precondition(ready(), message)
    }

    private static func controls<T: NSView>(_ type: T.Type, in view: NSView) -> [T] {
        if let control = view as? T { return [control] }
        return view.subviews.flatMap { controls(type, in: $0) }
    }

    private static func edit(_ runtime: ModuleRuntime) async throws -> (NSWindow, NSTextField) {
        guard runtime.perform(.init(moduleID: id, actionID: "edit")),
              let window = NSApp.windows.first(where: { $0.isVisible && $0.title == "便笺草稿 · 编辑便笺" }),
              let content = window.contentView else { fatalError("无法打开外装便笺编辑器") }
        window.alphaValue = 0
        try await wait("编辑器没有可输入文字的控件") {
            controls(NSTextField.self, in: content).contains(where: { $0.isEditable })
        }
        let field = controls(NSTextField.self, in: content).first(where: { $0.isEditable })!
        return (window, field)
    }

    private static func save(in window: NSWindow) {
        let command = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, characters: "s", charactersIgnoringModifiers: "s", isARepeat: false, keyCode: 1)!
        precondition(window.performKeyEquivalent(with: command), "编辑窗口未接收 ⌘S")
    }

    private static func card(_ module: any NotchModule) -> Data {
        let renderer = ImageRenderer(content: module.makeExpandedView().frame(width: 350))
        guard let data = renderer.cgImage?.dataProvider?.data else { fatalError("无法绘制外装便笺") }
        return data as Data
    }

    private static func checkAttachment(_ draft: any NotchModule, root: URL) async throws {
        let file = root.appending(path: "attachment.txt")
        let original = Data("便笺附件".utf8)
        try original.write(to: file)
        guard let receiver = draft as? any FileDropReceiving, receiver.receiveFiles([file]) else {
            fatalError("未接收本机附件")
        }
        let content = NSHostingView(rootView: draft.makeExpandedView().frame(width: 350))
        let panel = NSPanel(contentRect: CGRect(origin: .zero, size: content.fittingSize),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.alphaValue = 0
        panel.contentView = content
        panel.orderFront(nil)
        defer { panel.close() }
        try await wait("附件没有挂载拖出区域") { controls(FileDragSourceView.self, in: content).count == 1 }
        let source = controls(FileDragSourceView.self, in: content)[0]
        precondition(source.urls == [file] && source.canDrag)
        let before = card(draft)
        source.onCompletion?([file], false)
        let cancelled = card(draft)
        precondition(before != cancelled && source.urls == [file], "取消拖出应保留附件并给出反馈")
        let moved = root.appending(path: "moved.txt")
        try FileManager.default.moveItem(at: file, to: moved)
        // 文件离线时应在本进程内拒绝拖出，不启动系统拖动会话。
        func event(_ type: NSEvent.EventType, x: CGFloat) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: CGPoint(x: x, y: 12), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
        }
        source.mouseDown(with: event(.leftMouseDown, x: 12))
        source.mouseDragged(with: event(.leftMouseDragged, x: 20))
        let preserved = try Data(contentsOf: moved)
        precondition(card(draft) != cancelled && preserved == original, "找不到附件时应反馈并保留原件")
    }

    static func checkReplacement(_ draft: any NotchModule, root: URL,
                                 registry: ModuleRegistry, library: ModuleLibrary) async throws {
        let work = draft as! any ModuleWithTemporaryWork
        let original = library.plugins.installed(id)!
        func expectBlocked(repair: Bool = false) async throws {
            let version = repair ? "1.0.0" : "1.1.0"
            precondition(library.open([root.appending(path: "\(id)-\(version).notchplugin")]))
            try await wait("更新预览没有完成") { !library.reading }
            guard let review = library.pluginReview, review.repair == repair else { fatalError("未显示预期的安装预览") }
            review.trusted = true
            guard !library.confirm(review) else { throw PluginIssue("替换实例丢弃了临时附件") }
            precondition(library.error?.contains("附件") == true && library.plugins.installed(id) == original)
        }
        precondition(work.disableWarning == nil && work.quitWarning == nil)
        try await expectBlocked()
        precondition(registry.isEnabled(draft))
        registry.setEnabled(false, for: draft)
        try await expectBlocked()
        precondition(!registry.isEnabled(draft) && library.error?.contains("启用") == true)
        // 移走测试目录里的安装副本，重新导入同一份原包以触发修复。
        let archive = root.appending(path: "plugins/\(original.fileHash).notchplugin")
        try FileManager.default.moveItem(at: archive, to: root.appending(path: "backup.notchplugin"))
        try await expectBlocked(repair: true)
        library.enablePlugin(draft)
        precondition(registry.isEnabled(draft))
        let actions = draft as! any ModuleActionProviding
        guard let remove = actions.availableModuleActions.first(where: { $0.id == "remove-attachment" }) else {
            fatalError("旧版卡片应保留移除附件入口")
        }
        remove.action()
    }

    static func run(phase: String, root: URL, registry: ModuleRegistry, library: ModuleLibrary, layout: PageLayout,
                    install: (String, Int) async throws -> Void) async throws {
        let support = URL.applicationSupportDirectory
        guard support.path.hasPrefix(root.appending(path: "home").path + "/") else {
            fatalError("便笺示例仅能在独立的临时用户目录中运行")
        }
        let file = support.appending(path: "NotchBase/Shelves/\(id).plist")
        NSApplication.shared.setActivationPolicy(.prohibited)
        let editor = ModuleEditor { owner in
            (registry.enabledModules.first { $0.id == owner } as? any ModuleWithTemporaryWork)?.editorCloseWarning
        }
        let runtime = ModuleRuntime(registry: registry, editor: editor) { _, _, _ in false }
        runtime.connect()
        switch phase {
        case "draft-install":
            layout.setPageCount(3)
            try await install(id + "-1.0.0", 2)
            let draft = registry.enabledModules[0]
            precondition(draft.id == id && registry.isPlugin(draft))
            guard let work = draft as? any ModuleWithTemporaryWork, draft is any PageExitObserving,
                  let shelf = draft as? any ShelfRestoring, let settings = draft as? any ConfigurableModule
            else { fatalError("外装便笺缺少生命周期或设置接口") }
            precondition(shelf.removalDescription.contains("删除") && shelf.resetDescription.contains("保留"))

            // 目录不是可清理的便笺文件。清理失败必须保留安装、页码、原记录和重试入口。
            try FileManager.default.createDirectory(at: file, withIntermediateDirectories: true)
            library.removePlugin(draft, from: layout)
            precondition(registry.isEnabled(draft) && library.error != nil, "清理失败时应保留模块并显示原因")
            precondition(library.plugins.installed(id)?.info.version == "1.0.0" && layout.pageIndex(forModuleID: id) == 2)

            precondition(runtime.perform(.init(moduleID: id, actionID: "edit")) && !editor.isEditing,
                         "读取失败时应保留旧副本并允许重试")
            try FileManager.default.removeItem(at: file)
            registry.present([id], page: [id])
            let (window, field) = try await edit(runtime)
            precondition(work.editorCloseWarning == nil)
            field.selectText(nil)
            guard let input = field.currentEditor() as? NSTextView else { fatalError("便笺没有获取输入焦点") }
            input.insertText(text, replacementRange: input.selectedRange())
            try await wait("编辑后应保护未保存的草稿") { work.editorCloseWarning != nil }
            precondition(work.disableWarning != nil && work.quitWarning != nil)
            window.performClose(nil)
            try await wait("关闭时未出现放弃确认") { window.attachedSheet != nil }
            window.endSheet(window.attachedSheet!, returnCode: .alertFirstButtonReturn)
            try await wait("取消关闭后应继续编辑") { window.attachedSheet == nil }
            precondition(window.isVisible && field.stringValue == text && work.editorCloseWarning != nil)
            try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
            save(in: window)
            precondition(editor.isEditing && field.stringValue == text && work.disableWarning != nil, "保存失败不得关闭编辑器")

            let update = root.appending(path: id + "-1.1.0.notchplugin")
            precondition(library.open([update]))
            try await wait("更新预览没有完成") { !library.reading }
            guard let review = library.pluginReview else { fatalError("未显示可用更新") }
            review.trusted = true
            precondition(!library.confirm(review, in: layout), "更新不得直接放弃已有草稿")
            precondition(editor.isEditing && registry.isEnabled(draft) && field.stringValue == text)

            try FileManager.default.removeItem(at: file)
            save(in: window)
            try await wait("重试保存应关闭编辑器") { !editor.isEditing }
            precondition(work.disableWarning == nil && work.quitWarning == nil && work.editorCloseWarning == nil)
            let feedback = card(draft)
            registry.present([], page: [id])
            precondition(card(draft) == feedback, "滚动隐藏不应清除页面反馈")
            registry.present([])
            precondition(card(draft) != feedback, "离开页面应清除短期反馈")
            settings.restoreDefaults()
            let saved = try ShelfSnapshot(id).load()
            precondition(saved == [text], "重置偏好不应清除已保存的便笺")
            try await checkAttachment(draft, root: root)
            try await checkReplacement(draft, root: root, registry: registry, library: library)
            try await install(id + "-1.1.0", 0)
            precondition(library.plugins.installed(id)?.info.version == "1.1.0" && layout.pageIndex(forModuleID: id) == 2)
        case "draft-restore":
            precondition(registry.enabledModules.first?.id == id && layout.pageIndex(forModuleID: id) == 2)
            let draft = registry.enabledModules[0]
            let (window, field) = try await edit(runtime)
            precondition(field.stringValue == text, "更新或重启后丢失便笺")
            window.performClose(nil)
            precondition(!editor.isEditing)
            library.removePlugin(draft, from: layout)
            precondition(registry.modules.isEmpty && library.plugins.installed(id) == nil)
            precondition(!FileManager.default.fileExists(atPath: file.path), "移除成功后应清理副本")
            let original = try Data(contentsOf: root.appending(path: "moved.txt"))
            precondition(original == Data("便笺附件".utf8), "移除不应删除原件")
            try await install(id + "-1.0.0", 2)
            registry.setEnabled(false, for: registry.enabledModules[0])
        case "draft-disabled":
            guard let deferred = registry.modules.first, deferred is any DeferredModule else {
                fatalError("停用重启后只需恢复安装信息")
            }
            library.removePlugin(deferred, from: layout)
            precondition(registry.modules.isEmpty && library.plugins.installed(id) == nil)
        default: fatalError(phase)
        }
    }
}
