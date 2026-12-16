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
    /// 硬件刘海的矩形；屏幕没有刘海时为 nil。
    let notchRect: NSRect?

    var hasNotch: Bool { notchRect != nil }

    /// 鼠标进入这个区域会唤起刘海。
    var triggerRect: NSRect {
        if let notchRect {
            // 比硬件刘海略宽一点，鼠标擦边时也能触发。
            return notchRect.insetBy(dx: -8, dy: -3)
        }
        // 没有刘海时用顶部居中的一段菜单栏代替。
        return NSRect(
            x: screenFrame.midX - 150,
            y: screenFrame.maxY - menubarHeight,
            width: 300,
            height: menubarHeight
        )
    }

    /// 面板顶部相对屏幕顶部的偏移：无刘海时库会把悬浮面板放在菜单栏下面。
    var panelTopInset: CGFloat { hasNotch ? 0 : menubarHeight }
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

enum TargetScreen {
    /// 优先用带刘海的屏幕（通常是内置屏），没有刘海时用主屏。
    static func preferred() -> NSScreen? {
        NSScreen.screens.first { $0.hardwareNotchRect != nil } ?? NSScreen.main ?? NSScreen.screens.first
    }
}
