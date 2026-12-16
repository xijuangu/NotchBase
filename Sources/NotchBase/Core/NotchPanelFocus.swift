import AppKit
import ObjectiveC
import SwiftUI

/// 面板窗口的两处行为调整。只影响库的面板类，不影响其他窗口。
///
/// **键盘焦点。** DynamicNotchKit 的面板把 `canBecomeKey` 重写成了 `true`。窗口一旦成为焦点窗口，
/// 系统会为应用激活文本输入服务（TSM）。首次激活时的主线程初始化可能拖慢动效，
/// 实测会卡住 0.5–1 秒，收起动画跟着停顿。这里让面板不能成为焦点窗口：照常接收点击，但不抢键盘焦点。
/// 以后要做带文本输入的模块（比如便签），需要另外设计焦点策略。
///
/// **收起时的窗口淡出。** 库在收起动画开始 0.25 秒后，把窗口透明度在 0.15 秒内降到 0，再关掉窗口。
/// 窗口淡出会让还在收缩的面板看起来像“整体消失”，所以这里不淡出：把这次透明度写入换成一个
/// “透明度不变”的占位动画，库仍然等满 0.15 秒才关窗口（收起开始约 0.4 秒后），收起动画时长由 IslandMotion 统一提供。
/// 窗口关闭前，内容已经在 `fadeResidue` 里淡掉，画面上看不出窗口被关掉。
/// 把 `fadesOutOnHide` 改回 `true` 可以恢复库的淡出。
@MainActor
enum NotchPanelFocus {
    /// 收起时是否保留库的面板淡出。
    static var fadesOutOnHide = false

    private static var isConfigured = false
    fileprivate static var isHiding = false
    /// 本次收起里库的窗口淡出是否已经拦下过（库只调用一次）。
    fileprivate static var hasSuppressedFade = false

    /// 每次创建面板都设置层级。类级别的焦点和收尾适配只安装一次。
    static func configure(_ window: NSWindow) {
        window.level = IslandWindowLevel.panel
        guard !isConfigured, let panelClass = object_getClass(window) else { return }

        // canBecomeKey：面板类自己重写过，直接和替换实现交换。
        if let original = class_getInstanceMethod(panelClass, #selector(getter: NSWindow.canBecomeKey)),
           let replacement = class_getInstanceMethod(NSWindow.self, #selector(NSWindow.notchBaseCanBecomeKey)) {
            method_exchangeImplementations(original, replacement)
        }

        // animator：面板类没有自己的实现，给它加一个覆盖（替换实现）和一个 notchBaseAnimator（原始实现）。
        let animator = NSSelectorFromString("animator")
        if let original = class_getInstanceMethod(NSWindow.self, animator),
           let replacement = class_getInstanceMethod(NSWindow.self, #selector(NSWindow.notchBaseAnimator)) {
            class_addMethod(panelClass, #selector(NSWindow.notchBaseAnimator), method_getImplementation(original), method_getTypeEncoding(original))
            class_addMethod(panelClass, animator, method_getImplementation(replacement), method_getTypeEncoding(replacement))
        }

        isConfigured = true
        Log.debug("panel behaviour configured")
    }

    /// 在形状即将收起时把残余内容淡出。
    ///
    /// 库隐藏态的形状比硬件刘海每边宽 6pt（顶部圆角），阴影也要慢一点才收完。窗口在收起开始约 0.4 秒后
    /// 被库关掉，那时形状还在的话，这两条“肩膀”和阴影会突然消失。这里在形状收到刘海宽度前后把内容淡掉，
    /// 窗口关闭时画面已经是空的。
    ///
    /// 淡出由定时器触发，不从一开始就排上时间线：收起期间内容图层上没有透明度动画，
    /// 也没有遮罩，动画的合成开销和展开时一样。
    static func fadeResidue(_ window: NSWindow, motion: IslandMotion) {
        guard !fadesOutOnHide else { return }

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

    /// 库开始收起到收起结束之间为 true。
    static func beginHide() {
        isHiding = true
        hasSuppressedFade = false
    }

    static func endHide() {
        isHiding = false
    }
}

private extension NSWindow {
    @objc func notchBaseCanBecomeKey() -> Bool { false }

    @objc func notchBaseAnimator() -> Any {
        // 收起期间库的窗口淡出只调用一次：返回代理，把淡出换成占位动画（见 PanelAnimatorProxy）。
        if NotchPanelFocus.isHiding, !NotchPanelFocus.fadesOutOnHide, !NotchPanelFocus.hasSuppressedFade {
            NotchPanelFocus.hasSuppressedFade = true
            Log.debug("panel fade-out replaced by placeholder")
            return PanelAnimatorProxy(window: self)
        }
        return notchBaseAnimator()
    }
}

/// 顶替动画代理：把库最后的窗口淡出换成占位动画，其他消息转给窗口本身。
@MainActor
private final class PanelAnimatorProxy: NSObject {
    private let window: NSWindow

    init(window: NSWindow) {
        self.window = window
    }

    /// 库在这里把窗口透明度动画到 0，然后等这个动画播完（0.15 秒）才关窗口。
    /// 我们不让窗口淡出，但仍然要占满这 0.15 秒：正常收起比库自己的 0.25 秒等待长，
    /// 窗口关早了动画会被截断。这里排一个“透明度不变”的动画：窗口保持不透明，关闭时间和库原本的设计一样。
    @objc func setAlphaValue(_ alphaValue: CGFloat) {
        window.animator().alphaValue = window.alphaValue
    }

    override func forwardingTarget(for aSelector: Selector!) -> Any? { window }
}
