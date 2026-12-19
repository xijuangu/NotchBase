import AppKit
import SwiftUI

/// 给文件行或批量拖出按钮覆盖这块原生拖动区域。只向接收方提供文件引用及复制操作。
struct FileDragHandle: NSViewRepresentable {
    @EnvironmentObject private var session: PanelSession
    let urls: [URL]
    let onCompletion: ([URL], Bool) -> Void
    let onMissingFile: (URL) -> Void

    func makeNSView(context: Context) -> FileDragSourceView { FileDragSourceView() }

    func updateNSView(_ view: FileDragSourceView, context: Context) {
        view.session = session
        view.urls = urls
        view.onCompletion = onCompletion
        view.onMissingFile = onMissingFile
    }
}

extension FileDragHandle {
    /// 兼容只需要一次失败通知的本地模块。
    init(urls: [URL], onCompletion: @escaping ([URL], Bool) -> Void, onMissingFile: @escaping () -> Void) {
        self.init(urls: urls, onCompletion: onCompletion, onMissingFile: { _ in onMissingFile() })
    }
}

final class FileDragSourceView: NSView, NSDraggingSource {
    weak var session: PanelSession?
    var urls: [URL] = []
    var onCompletion: (([URL], Bool) -> Void)?
    var onMissingFile: ((URL) -> Void)?
    private var origin: NSPoint?
    private struct Export {
        let files: [URL]
        let session: PanelSession?
        let onCompletion: (([URL], Bool) -> Void)?
    }
    private var dragging: Export?

    override var mouseDownCanMoveWindow: Bool { false }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) { origin = event.locationInWindow }
    override func mouseUp(with event: NSEvent) { origin = nil }

    /// 批量拖出保持全有或全无，避免用户误以为所有条目都复制成功。
    static func firstUnavailable(in files: [URL]) -> URL? {
        files.first { !FileManager.default.fileExists(atPath: $0.path) }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let origin, dragging == nil,
              hypot(event.locationInWindow.x - origin.x, event.locationInWindow.y - origin.y) > 3 else { return }
        self.origin = nil
        let files = FileTransfer.localURLs(urls)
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
        dragging = Export(files: files, session: session, onCompletion: onCompletion)
        Log.debug("file export begin count=\(files.count)")
        let drag = beginDraggingSession(with: items, event: event, source: self)
        drag.draggingFormation = .stack
    }

    func draggingSession(_ session: NSDraggingSession, willBeginAt screenPoint: NSPoint) {
        dragging?.session?.isExporting = true
    }

    func draggingSession(_ session: NSDraggingSession,
                         sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? .copy : []
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        guard let export = dragging else { return }
        dragging = nil
        export.session?.isExporting = false
        Log.debug("file export end copied=\(operation.contains(.copy))")
        export.onCompletion?(export.files, operation.contains(.copy))
    }
}
