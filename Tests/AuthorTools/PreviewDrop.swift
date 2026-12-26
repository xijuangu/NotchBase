import AppKit

// Appended to the kit's original DropCount module. Drive the actual preview
// destination with a dedicated drag pasteboard and inspect the module's state.
@MainActor private var afterDisable: (() -> Void)?

extension DropCountModule {
    func activationDidChange(isActive: Bool) {
        guard isActive else {
            afterDisable?()
            afterDisable = nil
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [self] in
            guard let window = NSApp.windows.first(where: { $0.isVisible && $0.title.contains(title) }),
                  let target = window.delegate as? any NSDraggingDestination else { exit(2) }
            let drag = TestDrag()
            drag.draggingDestinationWindow = window
            let board = drag.draggingPasteboard
            let empty = result
            guard board.setString("测试", forType: .string),
                  target.draggingEntered?(drag) == .copy else { exit(3) }
            target.draggingExited?(drag)
            guard result == empty, target.performDragOperation?(drag) == false else { exit(4) }
            drag.draggingSequenceNumber += 1
            guard target.draggingEntered?(drag) == .copy,
                  target.performDragOperation?(drag) == true, result == "2 个字符",
                  target.performDragOperation?(drag) == false else { exit(5) }
            drag.draggingSequenceNumber += 1
            board.clearContents()
            let home = URL(fileURLWithPath: NSHomeDirectory())
            guard board.writeObjects([home as NSURL]) else { exit(6) }
            drag.draggingSourceOperationMask = .move
            guard target.draggingEntered?(drag) == [] else { exit(7) }
            drag.draggingSourceOperationMask = .copy
            guard target.draggingEntered?(drag) == .copy,
                  target.performDragOperation?(drag) == true, result == "1 个文件或文件夹" else { exit(8) }
            moduleActions[0].action()
            guard result == empty else { exit(9) }
            afterDisable = {
                defer { board.releaseGlobally() }
                guard target.draggingEntered?(drag) == [] else { exit(10) }
                print("PASS preview window · drop, cancel, reject move, clear and disable")
            }
            window.performClose(nil)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { exit(11) }
    }
}
