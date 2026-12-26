import NotchBaseSDK
import SwiftUI

/// 只通过已安装包的 SDK 接口、卡片和标准编辑窗口操作，不引用随附模块的具体类型。
@MainActor
enum InstalledShelfChecks {
    enum Phase { case installed, reopened, reenabled }

    private static let filesID = "dev.notchbase.file-shelf"
    private static let textID = "dev.notchbase.text-shelf"
    private static let oldText = ["  先前的资料\r\n", "第二段", "第三段", "第四段", "第五段", "第六段"]
    private static let newText = " \tlet value = \"e\u{301}\"\r\n"
    private static let options = [
        "modules.options.file-shelf": Data(#"{"showsFolder":false,"removeAfterDrag":true}"#.utf8),
        "modules.options.text-shelf": Data(#"{"capacity":6,"showsPreview":false}"#.utf8)
    ]

    private struct Fixture {
        let files: URL
        let text: URL
        let previous: URL
        let incoming: URL

        init(in root: URL) {
            let support = URL.applicationSupportDirectory
            precondition(support.path.hasPrefix(root.appending(path: "home").path + "/"),
                         "暂存测试必须在临时用户目录内运行")
            let directory = support.appending(path: "NotchBase/Shelves", directoryHint: .isDirectory)
            files = directory.appending(path: "files.plist")
            text = directory.appending(path: "text.plist")
            previous = root.appending(path: "旧文件.txt")
            incoming = root.appending(path: "本次投放.txt")
        }

        func expect(_ file: URL, _ values: [String]) throws {
            let actual = try PropertyListDecoder().decode([String].self, from: Data(contentsOf: file))
            precondition(actual.map { Data($0.utf8) } == values.map { Data($0.utf8) },
                         "未保留旧版 \(file.lastPathComponent) 的内容、顺序或原始编码")
        }
    }

    /// 移除随附来源后、安装独立包前，按旧格式准备两份合成列表和偏好。
    static func prepare(in root: URL) throws {
        let fixture = Fixture(in: root)
        try FileManager.default.createDirectory(at: fixture.files.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("旧原件".utf8).write(to: fixture.previous, options: .withoutOverwriting)
        try Data("新原件".utf8).write(to: fixture.incoming, options: .withoutOverwriting)
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        try encoder.encode([fixture.previous.path]).write(to: fixture.files)
        try encoder.encode(oldText).write(to: fixture.text)
        for (key, bytes) in options { UserDefaults.standard.set(bytes, forKey: key) }
        precondition(UserDefaults.standard.synchronize())
    }

    static func check(_ phase: Phase, in root: URL, registry: ModuleRegistry,
                      runtime: ModuleRuntime, editor: ModuleEditor) async throws {
        let fixture = Fixture(in: root)
        guard let files = registry.enabledModules.first(where: { $0.id == filesID }) as? any FileDropReceiving,
              let text = registry.enabledModules.first(where: { $0.id == textID }) as? any TextDropReceiving,
              registry.isPlugin(files), registry.isPlugin(text) else { fatalError("两张暂存卡片应由独立包提供") }
        for module: any NotchModule in [files, text] {
            guard let settings = module as? any ConfigurableModule, module is any ShelfRestoring,
                  module is any ModuleWithTemporaryWork else { fatalError("暂存模块缺少设置或工作保护") }
            _ = settings.makeSettingsView()
            _ = module.makeCompactLeadingView()
        }

        try await checkFiles(files, fixture: fixture, testDrag: phase == .installed)
        if phase == .installed {
            try await checkEditor(text, expected: oldText[0], runtime: runtime, editor: editor)
            precondition(text.receiveText(newText))
        }
        // 旧偏好指定只留最近六段。首次新增应替换最早一段，取消或放弃编辑都不应改写正文。
        try await checkEditor(text, expected: newText, runtime: runtime, editor: editor,
                              blockSaveAt: phase == .installed ? fixture.text : nil)
        try fixture.expect(fixture.text, [newText] + oldText.dropLast())
        try fixture.expect(fixture.files, [fixture.previous.path])
        print("PASS 独立暂存 · \(phase) · 旧偏好与列表、原文编码、拖出和编辑")
    }

    static func checkRemoval(in root: URL) throws {
        let fixture = Fixture(in: root)
        precondition(!FileManager.default.fileExists(atPath: fixture.files.path))
        precondition(!FileManager.default.fileExists(atPath: fixture.text.path))
        let previous = try Data(contentsOf: fixture.previous)
        let incoming = try Data(contentsOf: fixture.incoming)
        precondition(previous == Data("旧原件".utf8) && incoming == Data("新原件".utf8), "移除不应改动原件")
        for (key, bytes) in options { precondition(UserDefaults.standard.data(forKey: key) == bytes, "移除应保留偏好") }
    }

    private static func wait(_ message: String, until ready: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(4)
        while !ready() && .now < deadline { try await Task.sleep(for: .milliseconds(15)) }
        precondition(ready(), message)
    }

    private static func controls<T: NSView>(_ type: T.Type, in view: NSView) -> [T] {
        if let control = view as? T { return [control] }
        return view.subviews.flatMap { controls(type, in: $0) }
    }

    private static func checkFiles(_ files: any FileDropReceiving, fixture: Fixture, testDrag: Bool) async throws {
        let view = NSHostingView(rootView: files.makeExpandedView().frame(width: 354))
        let panel = NSPanel(contentRect: CGRect(origin: .zero, size: view.fittingSize),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.alphaValue = 0
        panel.contentView = view
        panel.orderFront(nil)
        defer { panel.close() }
        func source(_ urls: [URL]) -> FileDragSourceView? {
            controls(FileDragSourceView.self, in: view).first { $0.urls == urls }
        }
        try await wait("旧文件未在卡片中恢复") { source([fixture.previous]) != nil }
        guard testDrag else { return }
        let url = fixture.incoming
        precondition(files.receiveFiles([url, url]))
        try await wait("卡片应提供单项与批量拖出") { source([url]) != nil && source([url, fixture.previous]) != nil }
        guard let finish = source([url])?.onCompletion else { fatalError("未提供拖出反馈") }
        // 使用公开的 AppKit 回调模拟目标应用取消与复制。全程不向系统发起拖动。
        finish([url], false)
        try fixture.expect(fixture.files, [url.path, fixture.previous.path])
        finish([url], true)
        try fixture.expect(fixture.files, [fixture.previous.path])
    }

    private static func checkEditor(_ text: any TextDropReceiving, expected: String,
                                    runtime: ModuleRuntime, editor: ModuleEditor, blockSaveAt file: URL? = nil) async throws {
        guard runtime.perform(.init(moduleID: text.id, actionID: "edit")),
              let window = NSApp.windows.first(where: { $0.isVisible && $0.title == "文字暂存 · 编辑文字" }),
              let content = window.contentView else { fatalError("未打开文字编辑器") }
        window.alphaValue = 0
        func input() -> NSTextView? {
            controls(NSTextView.self, in: content).first { $0.string.utf8.elementsEqual(expected.utf8) }
        }
        try await wait("文字暂存未恢复正确的原文") { input() != nil }
        if let file {
            let entry = input()!
            let work = text as! any ModuleWithTemporaryWork
            entry.insertText("修改", replacementRange: NSRange(location: 0, length: 0))
            try await wait("编辑后缺少关闭、停用或退出确认") {
                work.editorCloseWarning != nil && work.disableWarning != nil && work.quitWarning != nil
            }
            window.performClose(nil)
            try await wait("关闭编辑器缺少放弃确认") { window.attachedSheet != nil }
            window.endSheet(window.attachedSheet!, returnCode: .alertFirstButtonReturn)
            try await wait("取消关闭后应继续编辑") { window.attachedSheet == nil && window.isVisible }
            // 暂时用目录占住副本位置，模拟编辑过程中写入失败。只向本进程的窗口发送保存命令。
            let manager = FileManager.default
            let backup = file.appendingPathExtension("backup")
            try manager.moveItem(at: file, to: backup)
            try manager.createDirectory(at: file, withIntermediateDirectories: false)
            let save = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)!
            precondition(window.performKeyEquivalent(with: save), "编辑器未接收 ⌘Return")
            precondition(editor.isEditing && work.editorCloseWarning != nil, "写入失败应留在编辑器")
            precondition(entry.string.utf8.elementsEqual(("修改" + expected).utf8))
            try manager.removeItem(at: file)
            try manager.moveItem(at: backup, to: file)
            window.performClose(nil)
            try await wait("再次关闭仍需确认") { window.attachedSheet != nil }
            window.endSheet(window.attachedSheet!, returnCode: .alertSecondButtonReturn)
        } else {
            window.performClose(nil)
        }
        try await wait("编辑器尚未关闭") { !editor.isEditing }
    }
}
