import AppKit
import Combine
import DynamicNotchKit
import SwiftUI

/// 将动画和窗口销毁串行化，避免在上一个 hide 的 continuation 返回前创建新窗口。
@MainActor
final class PanelWindowDriver {
    private let notch: DynamicNotch<AnyView, AnyView, AnyView>
    private let queue = PanelTransitionQueue<NSScreen>()
    private var closingController: NSWindowController?
    private var occlusionObserver: AnyCancellable?
    var onWindowRestored: (@MainActor () -> Void)?
    var desiredMode: PanelMode { queue.desiredMode }
    private(set) var resultStrip = false

    var window: NSWindow? { notch.windowController?.window }

    init(_ notch: DynamicNotch<AnyView, AnyView, AnyView>) {
        self.notch = notch
        NotchPanelFocus.install()
        configure()

        // 库还会异步监听屏幕变化，并自行在主屏显示新面板。只处理本应用此实例的窗口。
        // 等本次 orderFront 返回，库才把这个窗口交给 windowController。
        occlusionObserver = NotificationCenter.default.publisher(for: NSWindow.didChangeOcclusionStateNotification)
            .sink { [weak self] notification in
                guard let changed = notification.object as? NSPanel else { return }
                Task { @MainActor [weak self, weak changed] in
                    guard let self, let changed, changed === self.window,
                          changed.level == .screenSaver else { return }
                    changed.ignoresMouseEvents = true
                    if self.desiredMode == .hidden || self.closingController != nil {
                        self.discardIfHidden()
                    } else {
                        // 换屏时库可能用新窗口替换了已配置的窗口。
                        NotchPanelFocus.configure(changed)
                        self.onWindowRestored?()
                    }
                }
            }
    }

    func configure() {
        let motion = IslandMotion.current
        notch.transitionConfiguration.skipIntermediateHides = true
        notch.transitionConfiguration.openingAnimation = motion.opening
        notch.transitionConfiguration.closingAnimation = motion.closing
        notch.transitionConfiguration.conversionAnimation = motion.conversion
    }

    func stop() {
        queue.stop()
        close(closingController)
        closingController = nil
        occlusionObserver = nil
        onWindowRestored = nil
        window?.ignoresMouseEvents = true
        discardIfHidden()
    }

    func submit(_ mode: PanelMode, on screen: NSScreen?, retiring: Bool, resultStrip: Bool = false,
                willShow: @escaping @MainActor () -> Void,
                settled: @escaping @MainActor () -> Void) {
        guard !queue.isStopped else { return }
        self.resultStrip = resultStrip
        if mode == .hidden { window?.ignoresMouseEvents = true }
        queue.submit(mode, on: screen, retiring: retiring, run: { [weak self] in
            guard let self else { return }
            if mode == .hidden {
                // 保留旧视图观察 notch 的状态动画，接管窗口的最终关闭。
                // 当显示器休眠或窗口被遮挡时，AppKit 的透明度动画完成回调可能不返回。
                // 把旧控制器移出库，令其跳过额外的窗口淡出，再按同一动效的期限回收。
                let motion = IslandMotion.current
                let deadline = ContinuousClock.now.advanced(by: .seconds(motion.closingDuration + 0.03))
                closingController = notch.windowController
                notch.windowController = nil
                if let oldWindow = closingController?.window {
                    oldWindow.ignoresMouseEvents = true
                    NotchPanelFocus.fadeResidue(oldWindow, motion: motion)
                }
                await notch.hide()
                if closingController != nil {
                    try? await Task.sleep(until: deadline, clock: .continuous)
                    close(closingController)
                    closingController = nil
                }
                discardIfHidden()
            } else if let screen {
                let floating = screen.hardwareNotchRect == nil
                let converting = floating && window != nil
                willShow()
                // 库的 compact(on:) 会关闭悬浮窗口。无刘海时由内容视图切换两种尺寸。
                // 刘海两翼的高度固定。结果提醒借用下方画布，交互仍按紧凑区处理。
                if floating || mode == .expanded || resultStrip { await notch.expand(on: screen) }
                else { await notch.compact(on: screen) }
                if converting { try? await Task.sleep(for: .seconds(IslandMotion.current.conversionDuration)) }
            }
        }, settled: settled)
    }

    /// AppKit 可能继续持有已关闭的窗口。动画完成后摘下内容，结束对后续翻页的观察。
    private func close(_ controller: NSWindowController?) {
        guard let controller else { return }
        let retired = controller.window
        // 面板已经完成自定义收起，停用系统附加动效并结束尚未收尾的窗口淡入。
        retired?.animationBehavior = .none
        controller.close()
        retired?.alphaValue = 0
        retired?.contentView = nil
    }

    /// DynamicNotchKit 在屏幕参数变化后会重建一个主屏窗口，包括面板隐藏期间。
    func discardIfHidden() {
        guard desiredMode == .hidden || closingController != nil,
              let controller = notch.windowController else { return }
        controller.window?.ignoresMouseEvents = true
        close(controller)
        notch.windowController = nil
    }
}
