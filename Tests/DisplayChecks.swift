import Foundation

/// 合成 AppKit 屏幕坐标和手势样本，不访问实际显示器、窗口和用户偏好域。
@main
struct DisplayChecks {
    @MainActor
    static func main() async {
        let left = ScreenGeometry(screenFrame: CGRect(x: -1920, y: -180, width: 1920, height: 1080),
                                  menubarHeight: 24, notchRect: nil)
        let laptop = ScreenGeometry(screenFrame: CGRect(x: 0, y: 0, width: 1500, height: 960),
                                    menubarHeight: 32, notchRect: CGRect(x: 670, y: 928, width: 160, height: 32))
        let top = ScreenGeometry(screenFrame: CGRect(x: 120, y: 960, width: 1280, height: 720),
                                 menubarHeight: 0, notchRect: nil)
        let leftID = UUID()
        let a = DisplayInfo(id: leftID, name: "Monitor", geometry: left)
        let b = DisplayInfo(id: UUID(), name: "Mac", geometry: laptop)
        let c = DisplayInfo(id: nil, name: "Monitor", geometry: top)
        let catalog = DisplayCatalog(displays: [a, b, c])
        let noDisplays = DisplayCatalog(displays: [])
        let pointer = CGPoint(x: -960, y: 899)
        let gap = CGPoint(x: -30, y: 1320)

        precondition(DisplayPreference(stored: "invalid") == .automatic)
        for preference: DisplayPreference in [.automatic, .fixed(leftID), .followPointer] {
            precondition(DisplayPreference(stored: preference.stored) == preference)
            precondition(noDisplays.resolve(preference, at: pointer) == nil)
        }
        precondition(catalog.resolve(.automatic, at: pointer) == 1)
        precondition(catalog.resolve(.followPointer, at: pointer) == 0)
        precondition(catalog.resolve(.followPointer, at: gap) == 1)
        precondition(catalog.resolve(.followPointer, at: CGPoint(x: 760, y: 1610)) == 2)
        precondition(catalog.resolve(.fixed(leftID), at: .zero) == 0)
        precondition(DisplayCatalog(displays: [c, b]).resolve(.fixed(leftID), at: .zero) == 1)
        precondition(DisplayCatalog(displays: [c, b, a]).resolve(.fixed(leftID), at: .zero) == 2)
        precondition(DisplayCatalog(displays: [c, a]).resolve(.automatic, at: pointer) == 0)

        func next(_ point: CGPoint, visible: Bool = true, pinned: Bool = false, dragging: Bool = false) -> Int? {
            catalog.nextTarget(at: point, current: 1, visible: visible, pinned: pinned, dragging: dragging)
        }
        precondition(next(pointer) == 0 && next(pointer, pinned: true) == 1)
        let near = CGPoint(x: -960, y: 850)
        precondition(next(near) == 1 && next(near, dragging: true) == 0 && next(near, visible: false) == 0)
        precondition(next(CGPoint(x: 750, y: 961)) == 1, "相邻上屏底边不能触发下屏刘海")
        let seam = CGPoint(x: 750, y: 960)
        precondition(laptop.isTriggered(by: seam) && !top.containsPointer(seam))
        precondition(catalog.resolve(.followPointer, at: seam) == 1)
        precondition(next(CGPoint(x: -960, y: 900)) == 0)
        precondition(next(CGPoint(x: 760, y: 1680)) == 2)
        precondition(noDisplays.nextTarget(at: pointer, current: 1, visible: true, pinned: true, dragging: false) == nil)
        precondition(top.triggerRect.contains(CGPoint(x: 760, y: 1679)))
        precondition(!laptop.triggerRect.contains(CGPoint(x: 750, y: 961)))
        precondition(laptop.triggerRect.contains(CGPoint(x: 665, y: 940)))
        precondition(left.panelRect(fitting: .zero) == nil)
        let hit = left.panelRect(fitting: CGSize(width: 410, height: 325))
        precondition(hit?.midX == -960 && hit?.maxY == 856 && hit?.height == 291 && hit?.width == 382)
        precondition(!hit!.contains(CGPoint(x: -960, y: 866)))
        precondition(left.inApproach(CGPoint(x: -960, y: 866), to: hit!))
        precondition(!left.inApproach(CGPoint(x: -1116, y: 866), to: hit!))
        precondition(top.contentLimit < left.contentLimit && laptop.contentLimit <= 420)
        precondition(laptop.compactAvailable == CGSize(width: 101, height: 20))
        precondition(top.compactAvailable == CGSize(width: 300, height: 21))
        let narrow = ScreenGeometry(screenFrame: CGRect(x: 0, y: 0, width: 760, height: 650),
                                    menubarHeight: 33, notchRect: CGRect(x: 300, y: 617, width: 160, height: 33))
        precondition(narrow.compactAvailable == CGSize(width: 88, height: 21))
        let sideDock = ScreenGeometry(screenFrame: CGRect(x: -556, y: 0, width: 556, height: 790),
                                      menubarHeight: 24, notchRect: nil,
                                      workFrame: CGRect(x: -536, y: 0, width: 536, height: 766))
        precondition(sideDock.cardWidthLimit == 420, "居中面板为侧边程序坞、阴影和卡片边框留出余量")
        precondition(laptop.cardWidthLimit >= 600 && left.cardWidthLimit >= 600)

        precondition(PanelMode.hidden.resolved(on: nil) == .hidden)
        precondition(PanelMode.expanded.resolved(on: nil) == nil)
        precondition(PanelMode.compact.resolved(on: laptop) == .compact)
        precondition(PanelMode.compact.resolved(on: left) == .compact)
        precondition(!PanelMode.compact.shouldRun(desired: .expanded, changedDisplay: false))
        precondition(!PanelMode.hidden.shouldRun(desired: .expanded, changedDisplay: false))
        precondition(PanelMode.hidden.shouldRun(desired: .expanded, changedDisplay: true))
        precondition(PanelMode.expanded.shouldRun(desired: .expanded, changedDisplay: false))

        var swipe = PageSwipe()
        func turn(_ dx: CGFloat, _ t: Double, y: CGFloat = 0, begins: Bool = false,
                  momentum: Bool = false, precise: Bool = true) -> Int? {
            swipe.turn(x: dx, y: y, timestamp: t, began: begins, momentum: momentum, precise: precise)
        }
        precondition(turn(-35, 0) == nil && turn(-12, 0.1) == 1)
        precondition(turn(-52, 0.2) == nil && turn(-80, 0.6, momentum: true) == nil)
        precondition(turn(60, 0.8, y: 90) == nil && turn(60, 0.9) == -1)
        precondition(turn(-50, 1, begins: true) == 1 && turn(5, 2, precise: false) == -1)
        precondition(PageSwipe.turn(from: .zero, to: CGPoint(x: 60, y: 80)) == nil)
        precondition(PageSwipe.turn(from: .zero, to: CGPoint(x: -58, y: 2)) == 1)
        checkPointerReturn()
        await checkQueue()
        print("屏幕与交互检查通过 · 选屏、断开回退、重连、跨屏拖动、无刘海、隐藏菜单栏、状态切换、串行清理和翻页手势")
    }

    private static func checkPointerReturn() {
        var policy = PanelPointerReturn()
        let tall = CGRect(x: -1100, y: 360, width: 400, height: 420)
        let short = CGRect(x: -1100, y: 600, width: 400, height: 180)
        let low = CGPoint(x: tall.midX, y: 376)
        policy.resized(from: tall, to: short, at: CGPoint(x: low.x, y: 350))
        precondition(!policy.isActive, "已经离开的鼠标不能触发保护")
        policy.resized(from: tall, to: short, at: low)
        for offset in 0...6 {
            precondition(policy.holding(at: CGPoint(x: low.x, y: low.y - CGFloat(offset)), in: short))
        }
        precondition(!policy.holding(at: CGPoint(x: low.x, y: low.y - 7), in: short))
        policy.resized(from: tall, to: short, at: low)
        precondition(!policy.holding(at: CGPoint(x: low.x + 32, y: low.y), in: short))
        policy.resized(from: tall, to: short, at: low)
        precondition(policy.holding(at: CGPoint(x: low.x + 40, y: 450), in: short))
        precondition(!policy.holding(at: CGPoint(x: low.x + 40, y: 430), in: short))
        policy.resized(from: tall, to: short, at: low)
        policy.resized(from: short, to: tall, at: low)
        precondition(!policy.isActive, "面板重新覆盖指针后应恢复正常交互")
    }

    @MainActor
    private static func checkQueue() async {
        let queue = PanelTransitionQueue<NSObject>()
        let a = NSObject()
        let b = NSObject()
        var events: [String] = []
        @discardableResult
        func submit(_ mode: PanelMode, on screen: NSObject, retiring: Bool = false) -> Task<Void, Never> {
            queue.submit(mode, on: screen, retiring: retiring, run: {
                events.append("start \(mode)")
            }, settled: {
                events.append("end \(mode)")
            })
        }

        // 同一轮重复请求不能闪出过时的紧凑状态，也不能让同屏的关闭截断立即重开。
        submit(.compact, on: a)
        submit(.hidden, on: a)
        await submit(.expanded, on: a).value
        precondition(events == ["start expanded", "end expanded"])

        // 即使目标形态相同，跨屏或重建时也要让旧窗执行关闭。
        for (screen, force) in [(b, false), (b, true)] {
            events = []
            submit(.hidden, on: force ? b : a, retiring: force)
            await submit(.expanded, on: screen).value
            precondition(events == ["start hidden", "start expanded", "end expanded"])
        }

        // 在隐藏已经开始后打断。用 continuation 精确控制顺序，不依赖等待时长。
        events = []
        var activeClose: Task<Void, Never>?
        func pauseDuringClose() async -> CheckedContinuation<Void, Never> {
            await withCheckedContinuation { entered in
                activeClose = queue.submit(.hidden, on: b, retiring: false, run: {
                    events.append("closing")
                    await withCheckedContinuation { paused in entered.resume(returning: paused) }
                    precondition(!Task.isCancelled)
                    events.append("closed")
                }, settled: { events.append("end hidden") })
            }
        }
        let closing = await pauseDuringClose()
        let reopened = submit(.expanded, on: a)
        closing.resume()
        await reopened.value
        precondition(events == ["closing", "closed", "start expanded", "end expanded"])
        precondition(queue.desiredMode == .expanded)

        events = []
        let interrupted = await pauseDuringClose()
        let queued = submit(.expanded, on: b)
        queue.stop()
        interrupted.resume()
        await activeClose?.value
        await queued.value
        await submit(.expanded, on: b).value
        precondition(queue.isStopped && queue.desiredMode == .hidden && events == ["closing", "closed"])
    }
}
