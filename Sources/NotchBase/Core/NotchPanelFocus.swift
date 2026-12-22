import AppKit
import ObjectiveC
import SwiftUI

/// 仅适配窗口库的面板子类。文字编辑使用单独的编辑窗口。
@MainActor
enum NotchPanelFocus {
    private static var isConfigured = false

    static func install() {
        guard !isConfigured, let panelClass = NSClassFromString("DynamicNotchKit.DynamicNotchPanel"),
              panelClass is NSPanel.Type,
              let implementation = class_getInstanceMethod(NSWindow.self, #selector(NSWindow.notchBaseCanBecomeKey))
        else { return }
        class_replaceMethod(panelClass, #selector(getter: NSWindow.canBecomeKey),
                            method_getImplementation(implementation), method_getTypeEncoding(implementation))
        isConfigured = true
    }

    static func configure(_ window: NSWindow) {
        window.level = IslandWindowLevel.panel
        window.appearance = NSAppearance(named: .darkAqua)
        install()
    }

    /// 主动画只改变形状。最后几帧淡出比硬件刘海略宽的边缘和阴影。
    static func fadeResidue(_ window: NSWindow, motion: IslandMotion) {
        let endFadeDuration = motion.residueDuration
        let delay = max(0, motion.closingDuration - endFadeDuration)
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let layer = window.contentView?.layer else { return }

            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 1
            fade.toValue = 0
            fade.duration = endFadeDuration
            fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)

            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.opacity = 0
            CATransaction.commit()
            layer.add(fade, forKey: "notchEndFade")
            Log.debug("panel residue faded")
        }
    }
}

private extension NSWindow {
    @objc func notchBaseCanBecomeKey() -> Bool { false }
}
