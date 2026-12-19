import AppKit
import SwiftUI

@MainActor
private final class Receiver: FileDropReceiving {
    let id = "test"
    let title = "测试"
    let icon = "tray"
    var deliveries: [[URL]] = []
    func receiveFiles(_ urls: [URL]) -> Bool {
        deliveries.append(urls)
        return !urls.isEmpty
    }
    func makeExpandedView() -> AnyView { AnyView(EmptyView()) }
}

@MainActor
private final class TextReceiver: TextDropReceiving {
    let id = "text"
    let title = "选中文本"
    let icon = "text.alignleft"
    var received: [String] = []
    func receiveText(_ text: String) -> Bool { received.append(text); return true }
    func makeExpandedView() -> AnyView { AnyView(EmptyView()) }
}

@main
struct FileDropChecks {
    @MainActor
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        Task { @MainActor in
            await checkDelivery()
            exit(0)
        }
        app.run()
    }

    @MainActor
    private static func checkDelivery() async {
        let sender = TestDrag()
        let board = sender.draggingPasteboard
        defer { board.releaseGlobally() }
        let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
        let files = [root.appendingPathComponent("README.md"),root.appendingPathComponent("docs",isDirectory:true)]
        let geometry = ScreenGeometry(screenFrame: CGRect(x: -5100, y: 0, width: 500, height: 800),
                                      menubarHeight: 22, notchRect: nil)
        func destination(_ panel: NSPanel) -> FileDropController {
            guard let handler = panel.delegate as? FileDropController else { fatalError("窗口缺少投放代理") }
            return handler
        }
        let receiver = Receiver()
        let session = PanelSession()
        var enabled = true
        var results: [String?] = []
        let handler = FileDropController(session: session, resolve: { enabled ? receiver : nil },
                                         onEnd: { results.append($0) })
        handler.arm(geometry: geometry, panelRect: nil)
        guard let window = handler.transient else { fatalError("缺少接收窗口") }
        guard window.level.rawValue < Int(CGWindowLevelForKey(.draggingWindow)),
              window.level.rawValue > IslandWindowLevel.panel.rawValue,
              IslandWindowLevel.panel.rawValue > NSWindow.Level.mainMenu.rawValue else {
            print("层级错误 · 投放区", window.level.rawValue, "拖放", CGWindowLevelForKey(.draggingWindow))
            exit(1)
        }
        sender.draggingDestinationWindow = window
        precondition(session.dropPrompt == nil)
        precondition(board.setString("file:///tmp/invalid", forType: .string))
        precondition(destination(window).draggingEntered(sender).isEmpty && FileTransfer.read(board).isEmpty)
        board.clearContents()
        precondition(board.writeObjects(files as [NSURL]))
        sender.draggingSourceOperationMask = .move
        precondition(destination(window).draggingEntered(sender).isEmpty && session.dropPrompt == nil)
        sender.draggingSourceOperationMask = [.move, .copy]
        precondition(destination(window).draggingEntered(sender) == .copy)
        precondition(destination(window).draggingUpdated(sender) == .copy && session.dropPrompt?.title == receiver.title)
        precondition(destination(window).prepareForDragOperation(sender) && receiver.deliveries.isEmpty)
        // 旧版的 120 ms 定时器会在这里把鼠标松手误判为取消。
        try? await Task.sleep(for: .milliseconds(210))
        sender.draggingLocation = .init(x: -20, y: -20)
        precondition(handler.isActive && destination(window).performDragOperation(sender))
        destination(window).draggingEnded(sender)
        precondition(!destination(window).performDragOperation(sender) && !handler.isActive && session.dropPrompt == nil)
        precondition(results == [receiver.id] && receiver.deliveries[0].map(\.path) == files.map(\.path))

        let expanded = NSPanel(contentRect: window.frame, styleMask: [.borderless, .nonactivatingPanel],
                               backing: .buffered, defer: false)
        expanded.isReleasedWhenClosed = false
        let rect = expanded.frame.insetBy(dx: 10, dy: 10)
        handler.attach(to: expanded, rect: rect)
        sender.draggingDestinationWindow = expanded
        sender.draggingSequenceNumber += 1
        sender.draggingLocation = .zero
        precondition(destination(expanded).draggingEntered(sender).isEmpty)
        sender.draggingLocation = .init(x: 100, y: 50)
        session.isExporting = true
        precondition(destination(expanded).draggingUpdated(sender).isEmpty)
        session.isExporting = false
        precondition(destination(expanded).draggingUpdated(sender) == .copy)
        destination(expanded).draggingExited(sender)
        destination(expanded).draggingEnded(sender)
        precondition(!destination(expanded).performDragOperation(sender) && results == [receiver.id, nil])
        precondition(destination(expanded).draggingEntered(sender) == .copy)
        precondition(destination(expanded).prepareForDragOperation(sender))
        enabled = false
        precondition(!destination(expanded).performDragOperation(sender) && receiver.deliveries.count == 1)
        enabled = true
        sender.draggingSequenceNumber += 1
        precondition(destination(expanded).draggingEntered(sender) == .copy)
        precondition(destination(expanded).prepareForDragOperation(sender))
        precondition(destination(expanded).performDragOperation(sender))
        precondition(receiver.deliveries.count == 2 && results == [receiver.id, nil, nil, receiver.id])
        handler.attach(to: nil, rect: nil)
        precondition(expanded.delegate == nil)
        let text = TextReceiver()
        var textEnabled = true
        var preferred = text
        let other = TextReceiver()
        let routed = FileDropController(session: session, resolve: { receiver },
                                        resolveText: { textEnabled ? preferred : nil },
                                        onEnd: { results.append($0) })
        routed.attach(to: expanded, rect: rect)
        func offer(_ value: String) {
            sender.draggingSequenceNumber += 1
            board.clearContents()
            precondition(board.setString(value, forType: .string))
            precondition(routed.draggingEntered(sender) == .copy)
            precondition(session.dropPrompt?.title == text.title)
            precondition(routed.prepareForDragOperation(sender))
        }
        offer("  NotchBase 内容  ")
        precondition(text.received.isEmpty && routed.performDragOperation(sender))
        precondition(text.received == ["  NotchBase 内容  "] && results.last == text.id)
        precondition(!routed.performDragOperation(sender))
        offer("  ")
        precondition(!routed.performDragOperation(sender))
        offer(String(repeating: "x", count: DropKind.maxTextBytes + 1))
        precondition(!routed.performDragOperation(sender))
        offer("不会转交")
        textEnabled = false
        routed.refreshTargets()
        precondition(!routed.performDragOperation(sender) && session.dropPrompt == nil)
        textEnabled = true
        routed.refreshTargets()
        offer("目标已变")
        preferred = other
        routed.refreshTargets()
        precondition(routed.draggingUpdated(sender).isEmpty)
        precondition(!routed.prepareForDragOperation(sender) && !routed.performDragOperation(sender))
        precondition(other.received.isEmpty)
        preferred = text
        offer("类型已变")
        board.clearContents()
        precondition(board.writeObjects(files as [NSURL]))
        precondition(!routed.performDragOperation(sender))
        precondition(receiver.deliveries.count == 2 && text.received.count == 1)
        precondition(DropKind(types: [.string, .fileURL]) == .files)
        routed.attach(to: nil, rect: nil)
        expanded.close()
        print("AppKit 投放通过 · 系统拖放层级、窗口回调、延迟松手、文件和文件夹、文本限额及类型变化、退出重入、拒绝移动与自投、仅交付一次")
    }
}
