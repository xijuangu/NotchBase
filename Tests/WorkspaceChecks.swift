import SwiftUI

@MainActor
private final class DefaultWorkspace: WorkspaceModule {
    let id = "test"
    let title = "测试"
    let icon = "terminal"
    let workspaceMinimumSize = NSSize(width: 550, height: 290)
    let workspaceInitialSize = NSSize(width: 850, height: 500)
    func handleWorkspaceKey(_ event: NSEvent) -> Bool { false }
    func workspaceDidClose() {}
    func makeExpandedView() -> AnyView { AnyView(EmptyView()) }
}

@main
struct WorkspaceChecks {
    @MainActor
    static func main() {
        let workspace: any WorkspaceModule = DefaultWorkspace()
        precondition(!workspace.workspaceDropsFromTop)
        let size = workspace.workspaceInitialSize
        let notebook = NSRect(x: 0, y: 0, width: 1440, height: 900)
        let external = NSRect(x: -940, y: -390, width: 940, height: 720)
        let docked = NSRect(x: -830, y: -390, width: 830, height: 696)
        let uuid = UUID()
        let catalog = DisplayCatalog(displays: [
            DisplayInfo(id: uuid, name: "外接", geometry: .init(screenFrame: external, menubarHeight: 24, notchRect: nil)),
            DisplayInfo(id: UUID(), name: "内建", geometry: .init(screenFrame: notebook, menubarHeight: 35,
                notchRect: NSRect(x: 620, y: 865, width: 200, height: 35)))
        ])
        let pointer = NSPoint(x: -600, y: 320)
        precondition(catalog.resolve(.automatic, at: pointer) == 1)
        precondition(catalog.resolve(.fixed(uuid), at: .zero) == 0)
        precondition(catalog.resolve(.fixed(UUID()), at: pointer) == 1)
        precondition(catalog.resolve(.followPointer, at: pointer) == 0)
        let top = WorkspacePlacement(screenFrame: notebook, visibleFrame: notebook, safeTop: 35, pinned: false)
        let panel = top.frame(for: size)!
        precondition(panel.size == size && panel.midX == notebook.midX && panel.maxY == 849)
        let fixed = WorkspacePlacement(screenFrame: external, visibleFrame: docked, safeTop: 0, pinned: false)
        let aligned = fixed.frame(for: size)!
        precondition(docked.contains(aligned) && aligned.minX == docked.minX + 16)
        precondition(aligned.maxY == docked.maxY - 16 && aligned.height == size.height)
        let pinned = WorkspacePlacement(screenFrame: external, visibleFrame: docked, safeTop: 0, pinned: true)
        let lower = pinned.frame(for: size)!
        precondition(docked.contains(lower) && lower.maxY < external.midY && lower.height >= 290)
        let small = WorkspacePlacement(screenFrame: NSRect(x: 0, y: 0, width: 1280, height: 720),
            visibleFrame: NSRect(x: 0, y: 64, width: 1280, height: 630), safeTop: 0, pinned: true)
        let short = small.frame(for: size)!
        precondition(short.height == 264 && short.minY == 80 && short.maxY == 344)
        let detached = WorkspacePlacement(screenFrame: external, visibleFrame: notebook, safeTop: 0, pinned: false)
        precondition(detached.frame(for: size) == nil)
        precondition(top.frame(for: .zero) == nil)
        print("工作区检查通过 · 默认独立窗口、屏幕策略、负坐标、安全区、侧边 Dock 与图钉避让")
    }
}
