import AppKit
import SwiftUI

/// 给文件行或批量拖出按钮覆盖这块原生拖动区域。只向接收方提供文件引用及复制操作。
struct FileDragHandle: NSViewRepresentable {
    @EnvironmentObject private var session: PanelSession
    let urls: [URL]
    let onCompletion: ([URL], Bool) -> Void
    let onMissingFile: () -> Void

    func makeNSView(context: Context) -> FileDragSourceView { FileDragSourceView() }

    func updateNSView(_ view: FileDragSourceView, context: Context) {
        view.session = session
        view.urls = urls
        view.onCompletion = onCompletion
        view.onMissingFile = onMissingFile
    }
}

final class FileDragSourceView: NSView, NSDraggingSource {
    weak var session: PanelSession?
    var urls: [URL] = []
    var onCompletion: (([URL], Bool) -> Void)?
    var onMissingFile: (() -> Void)?
    private var origin: NSPoint?
    private var dragging: [URL] = []

    override var mouseDownCanMoveWindow: Bool { false }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) { origin = event.locationInWindow }
    override func mouseUp(with event: NSEvent) { origin = nil }

    override func mouseDragged(with event: NSEvent) {
        guard let origin, dragging.isEmpty,
              hypot(event.locationInWindow.x - origin.x, event.locationInWindow.y - origin.y) > 3 else { return }
        self.origin = nil
        let files = FileTransfer.localURLs(urls)
        guard !files.isEmpty, files.allSatisfy({ FileManager.default.fileExists(atPath: $0.path) }) else {
            onMissingFile?()
            return
        }
        let point = convert(event.locationInWindow, from: nil)
        let items = files.map { url in
            let item = NSDraggingItem(pasteboardWriter: url as NSURL)
            item.setDraggingFrame(NSRect(x: point.x - 16, y: point.y - 16, width: 32, height: 32),
                                  contents: NSWorkspace.shared.icon(forFile: url.path))
            return item
        }
        dragging = files
        Log.debug("file export begin count=\(files.count)")
        let drag = beginDraggingSession(with: items, event: event, source: self)
        drag.draggingFormation = .stack
    }

    func draggingSession(_ session: NSDraggingSession, willBeginAt screenPoint: NSPoint) {
        self.session?.isExporting = true
    }

    func draggingSession(_ session: NSDraggingSession,
                         sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? .copy : []
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        let files = dragging
        dragging = []
        self.session?.isExporting = false
        Log.debug("file export end copied=\(operation.contains(.copy))")
        onCompletion?(files, operation.contains(.copy))
    }
}
