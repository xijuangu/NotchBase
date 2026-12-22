import AppKit

/// 两个窗口都要显示在菜单栏上方、系统拖动图像下方。库默认的屏保层会盖住拖动图像。
enum IslandWindowLevel {
    static let panel = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
    static let dropTarget = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 2)
}

/// 目标屏幕和刘海的几何信息（屏幕坐标系，原点在左下角）。
struct ScreenGeometry: Equatable {
    let screenFrame: NSRect
    let menubarHeight: CGFloat
    /// 硬件刘海的矩形。无刘海的屏幕取 nil。
    let notchRect: NSRect?

    var hasNotch: Bool { notchRect != nil }

    /// 鼠标进入这个区域会唤起刘海。
    var triggerRect: NSRect {
        if let notchRect {
            // 比硬件刘海略宽一点，鼠标擦边时也能触发。
            return notchRect.insetBy(dx: -8, dy: -3).intersection(screenFrame)
        }
        // 全屏或自动隐藏菜单栏时，visibleFrame 可能与 frame 等高，仍保留顶部入口。
        let height = max(20, menubarHeight)
        return NSRect(
            x: screenFrame.midX - 150,
            y: screenFrame.maxY - height,
            width: 300,
            height: height
        ).intersection(screenFrame)
    }

    /// 与 AppKit 非翻转指针坐标一致，包含最上方像素、排除下边界。上下排列的屏幕不会争抢边界。
    func containsPointer(_ point: NSPoint) -> Bool {
        NSMouseInRect(point, screenFrame, false)
    }

    func isTriggered(by point: NSPoint) -> Bool {
        NSMouseInRect(point, triggerRect, false)
    }

    /// 库的窗口高度是屏幕的一半。预留刘海、标题行和窗口内边距。
    var contentLimit: CGFloat {
        let reserved = (notchRect?.height).map { $0 + 64 } ?? (116 + menubarHeight)
        return max(100, min(420, floor(screenFrame.height / 2 - reserved)))
    }

    // DynamicNotchKit 悬浮样式的内容内边距和透明阴影留白。
    static let floatingInset: CGFloat = 15
    static let floatingMargin: CGFloat = 20

    func panelRect(fitting size: NSSize) -> NSRect? {
        let shadow = hasNotch ? 0 : Self.floatingMargin
        let width = size.width - 2 * shadow, height = size.height - 2 * shadow
        guard width > 0, height > 0 else { return nil }
        let margin: CGFloat = 6
        let top = screenFrame.maxY - (hasNotch ? 0 : menubarHeight + shadow)
        return NSRect(x: screenFrame.midX - width / 2 - margin, y: top - height - margin,
                      width: width + margin * 2, height: height + margin).intersection(screenFrame)
    }

    /// 在菜单栏和悬浮面板之间移动时保持展示，留白内的点击仍交给下面的窗口。
    func inApproach(_ point: NSPoint, to panel: NSRect) -> Bool {
        !hasNotch && point.y >= panel.maxY && point.y <= triggerRect.minY &&
            abs(point.x - panel.midX) <= triggerRect.width / 2
    }
}

extension NSScreen {
    /// 硬件刘海的矩形。取法和 DynamicNotchKit 一致，保证两边对得上。
    var hardwareNotchRect: NSRect? {
        guard
            let left = auxiliaryTopLeftArea?.width,
            let right = auxiliaryTopRightArea?.width,
            safeAreaInsets.top > 0
        else { return nil }

        let width = frame.width - left - right
        guard width > 0 else { return nil }

        return NSRect(
            x: frame.midX - width / 2,
            y: frame.maxY - safeAreaInsets.top,
            width: width,
            height: safeAreaInsets.top
        )
    }

    var screenGeometry: ScreenGeometry {
        ScreenGeometry(
            screenFrame: frame,
            menubarHeight: frame.maxY - visibleFrame.maxY,
            notchRect: hardwareNotchRect
        )
    }
}

/// 只在启动和屏幕变化时取一次快照，指针移动时不读系统显示器属性。
struct DisplayInfo: Equatable {
    let id: UUID?
    let name: String
    let geometry: ScreenGeometry

    @MainActor
    init(_ screen: NSScreen) {
        let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
        let cfID = number.flatMap { CGDisplayCreateUUIDFromDisplayID($0.uint32Value)?.takeRetainedValue() }
        id = cfID.flatMap { UUID(uuidString: CFUUIDCreateString(nil, $0) as String) }
        name = screen.localizedName
        geometry = screen.screenGeometry
    }

    init(id: UUID?, name: String, geometry: ScreenGeometry) {
        self.id = id
        self.name = name
        self.geometry = geometry
    }
}
