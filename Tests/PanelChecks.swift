import AppKit
import SwiftUI

/// 集成检查会短暂显示真实的岛，用隔离偏好和项目内的文件引用，不合成任何系统鼠标事件。
@main
struct PanelChecks {
    @MainActor
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        Task { @MainActor in
            await exercisePanel()
            exit(0)
        }
        app.run()
    }

    @MainActor
    private static func exercisePanel() async {
        let suite = "dev.notchbase.panel-checks." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let registry = ModuleRegistry(defaults: defaults)
        let layout = PageLayout(defaults: defaults)
        layout.setPageCount(2)
        BuiltInModules.register(in: registry, defaults: defaults)
        guard let shelf = registry.enabledModules.compactMap({ $0 as? FileShelfModule }).first
        else { fatalError("默认配置缺少文件中转") }
        let controller = NotchCoordinator(settings: AppSettings(defaults: defaults), registry: registry, pageLayout: layout)
        controller.start()
        controller.showPinned(.compact)
        try? await Task.sleep(for: .milliseconds(520))
        controller.expand()
        try? await Task.sleep(for: .milliseconds(550))

        guard let window = NSApp.windows.first(where: { $0.isVisible && $0.delegate is FileDropController }),
              let host = window.contentView, let drop = window.delegate as? FileDropController
        else { fatalError("找不到已注册投放的岛窗口") }
        precondition(!window.canBecomeKey && window.level == IslandWindowLevel.panel)
        precondition(window.level.rawValue < Int(CGWindowLevelForKey(.draggingWindow)))

        let sender = TestDrag()
        sender.draggingDestinationWindow = window
        sender.draggingLocation = .init(x: window.frame.width / 2, y: window.frame.height - 105)
        let files = ["README.md", "docs", "Tests", "Package.swift"].map { URL(fileURLWithPath: $0).standardizedFileURL }
        defer { sender.draggingPasteboard.releaseGlobally() }
        precondition(sender.draggingPasteboard.writeObjects(files as [NSURL]))
        precondition(drop.draggingEntered(sender) == .copy && controller.session.dropPrompt != nil)
        precondition(drop.prepareForDragOperation(sender))
        try? await Task.sleep(for: .milliseconds(210))
        precondition(drop.performDragOperation(sender))
        try? await Task.sleep(for: .milliseconds(430))
        precondition(shelf.files.map(\.path) == files.map(\.path))

        func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
        let sources = descendants(host).compactMap { $0 as? FileDragSourceView }
        var hits = Set<Int>()
        for source in sources {
            let p = source.convert(NSPoint(x: source.bounds.midX, y: source.bounds.midY), to: host.superview)
            if host.hitTest(p) === source, source.session === controller.session { hits.insert(source.urls.count) }
        }
        precondition(hits.contains(1) && hits.contains(files.count), "文件行或批量拖出区域无法命中")
        window.ignoresMouseEvents = false
        controller.session.isExporting = true
        precondition(window.ignoresMouseEvents && controller.session.isPinned)
        controller.session.isExporting = false

        let height = host.fittingSize.height
        layout.setCurrentPage(1)
        try? await Task.sleep(for: .milliseconds(440))
        precondition(host.fittingSize.height < height)
        layout.setCurrentPage(0)
        try? await Task.sleep(for: .milliseconds(440))
        precondition(abs(host.fittingSize.height - height) < 1)
        controller.hide()
        try? await Task.sleep(for: .milliseconds(550))
        precondition(controller.mode == .hidden && !window.isVisible)

        // 若每个请求都等完库的 400 ms 固定等待，最后一次收起会明显滞后。
        for _ in 0..<2 {
            controller.showPinned(.compact)
            try? await Task.sleep(for: .milliseconds(90))
            controller.expand()
            try? await Task.sleep(for: .milliseconds(60))
            controller.hide()
            try? await Task.sleep(for: .milliseconds(560))
            precondition(controller.mode == .hidden && !NSApp.windows.contains(where: { $0.isVisible }))
        }

        controller.showPinned()
        try? await Task.sleep(for: .milliseconds(520))
        controller.hide()
        try? await Task.sleep(for: .milliseconds(80))
        controller.showPinned()
        try? await Task.sleep(for: .milliseconds(950))
        let visible = NSApp.windows.filter { $0.isVisible }
        precondition(controller.mode == .expanded && visible.count == 1 && visible[0].level == IslandWindowLevel.panel)
        controller.hide()
        try? await Task.sleep(for: .milliseconds(550))
        precondition(controller.mode == .hidden && !NSApp.windows.contains(where: { $0.isVisible }))
        print("窗口检查通过 · 层级、模拟交付、单项与批量命中、拖出穿透、分页高度、快速开合与中途重开")
    }
}
