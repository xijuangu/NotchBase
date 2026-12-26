import AppKit
import SwiftUI

private struct FileDragRoute: EnvironmentKey, Sendable {
    static let defaultValue = Self(isCurrent: { true }, activity: { _ in })
    let isCurrent: @MainActor @Sendable () -> Bool
    let activity: @MainActor @Sendable (Bool) -> Void
}

private extension EnvironmentValues {
    var fileDragRoute: FileDragRoute {
        get { self[FileDragRoute.self] }
        set { self[FileDragRoute.self] = newValue }
    }
}

public extension View {
    /// 宿主为卡片关联当前启用会话。拖动跨越卡片重绘时，结束事件仍会送达原窗口。
    func moduleFileDrag(isCurrent: @escaping @MainActor @Sendable () -> Bool,
                        activity: @escaping @MainActor @Sendable (Bool) -> Void) -> some View {
        environment(\.fileDragRoute, FileDragRoute(isCurrent: isCurrent, activity: activity))
    }
}

/// 覆盖文件行或按钮，让用户向其他应用拖出本机文件。仅允许复制，取消时 copied 为 false。
public struct FileDragHandle: NSViewRepresentable {
    @Environment(\.fileDragRoute) private var route
    let urls: [URL]
    let onCompletion: ([URL], Bool) -> Void
    let onMissingFile: (URL) -> Void

    public init(urls: [URL], onCompletion: @escaping ([URL], Bool) -> Void,
                onMissingFile: @escaping (URL) -> Void) {
        self.urls = urls
        self.onCompletion = onCompletion
        self.onMissingFile = onMissingFile
    }

    public init(urls: [URL], onCompletion: @escaping ([URL], Bool) -> Void, onMissingFile: @escaping () -> Void) {
        self.init(urls: urls, onCompletion: onCompletion, onMissingFile: { _ in onMissingFile() })
    }

    /// 筛选本机文件 URL，按原顺序去重并保留符号链接。
    public nonisolated static func localURLs(_ urls: [URL]) -> [URL] {
        var paths: Set<String> = []
        return urls.compactMap { url in
            guard url.isFileURL, url.host == nil || url.host == "" || url.host == "localhost",
                  url.path.hasPrefix("/") else { return nil }
            let file = url.standardizedFileURL
            guard paths.insert(file.path).inserted else { return nil }
            return file
        }
    }

    public func makeNSView(context: Context) -> FileDragSourceView { FileDragSourceView() }

    public func updateNSView(_ view: FileDragSourceView, context: Context) {
        view.route = route
        view.urls = urls
        view.onCompletion = onCompletion
        view.onMissingFile = onMissingFile
    }
}

/// FileDragHandle 的 AppKit 拖动区域，可直接用于原生视图。
public final class FileDragSourceView: NSView, NSDraggingSource {
    fileprivate var route = FileDragRoute.defaultValue
    public var urls: [URL] = []
    public var onCompletion: (([URL], Bool) -> Void)?
    public var onMissingFile: ((URL) -> Void)?
    public var canDrag: Bool { route.isCurrent() }
    private var origin: NSPoint?
    private struct Export {
        let files: [URL]
        let route: FileDragRoute
        let onCompletion: (([URL], Bool) -> Void)?
    }
    private var dragging: Export?

    public override var mouseDownCanMoveWindow: Bool { false }

    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    public override func mouseDown(with event: NSEvent) { origin = event.locationInWindow }
    public override func mouseUp(with event: NSEvent) { origin = nil }

    /// 批量拖出保持全有或全无，避免用户误以为所有条目都复制成功。
    public static func firstUnavailable(in files: [URL]) -> URL? {
        files.first { !FileManager.default.fileExists(atPath: $0.path) }
    }

    public override func mouseDragged(with event: NSEvent) {
        guard let origin, dragging == nil, canDrag,
              hypot(event.locationInWindow.x - origin.x, event.locationInWindow.y - origin.y) > 3 else { return }
        self.origin = nil
        let files = FileDragHandle.localURLs(urls)
        guard !files.isEmpty else { return }
        if let missing = Self.firstUnavailable(in: files) {
            onMissingFile?(missing)
            return
        }
        let point = convert(event.locationInWindow, from: nil)
        // 堆叠只显示前几项。大批量拖出时避免为每个引用单独加载文件图标。
        let fallback = files.count > 3 ? NSImage(named: NSImage.multipleDocumentsName) : nil
        let items = files.enumerated().map { index, url in
            let item = NSDraggingItem(pasteboardWriter: url as NSURL)
            let icon = (index >= 3 ? fallback : nil) ?? NSWorkspace.shared.icon(forFile: url.path)
            item.setDraggingFrame(NSRect(x: point.x - 16, y: point.y - 16, width: 32, height: 32), contents: icon)
            return item
        }
        // 拖动期间卡片可能因翻页或设置变化而重绘，始终通知发起拖动时的模块和面板。
        dragging = Export(files: files, route: route, onCompletion: onCompletion)
        let drag = beginDraggingSession(with: items, event: event, source: self)
        drag.draggingFormation = .stack
    }

    public func draggingSession(_ session: NSDraggingSession, willBeginAt screenPoint: NSPoint) {
        dragging?.route.activity(true)
    }

    public func draggingSession(_ session: NSDraggingSession,
                         sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? .copy : []
    }

    public func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        guard let export = dragging else { return }
        dragging = nil
        export.route.activity(false)
        guard export.route.isCurrent() else { return }
        export.onCompletion?(export.files, operation.contains(.copy))
    }
}
