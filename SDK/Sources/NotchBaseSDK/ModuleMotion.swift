import SwiftUI

/// 卡片与面板共享的交互反馈。通过 @Environment(\.islandMotion) 读取系统的减弱动态效果选择。
public struct IslandMotion: Equatable {
    public let reduced: Bool

    public init(reduced: Bool) { self.reduced = reduced }

    public var feedbackDuration: TimeInterval { reduced ? 0.08 : 0.16 }

    public func appear(_ duration: TimeInterval) -> Animation {
        reduced ? .easeOut(duration: duration)
            : .timingCurve(0.24, 0.70, 0.24, 1, duration: duration)
    }

    public var page: Animation? { reduced ? nil : appear(0.22) }
    public var feedback: Animation { appear(feedbackDuration) }
    public var resize: Animation? { reduced ? nil : .smooth(duration: 0.26) }
    public var press: Animation? { reduced ? nil : .easeOut(duration: 0.105) }
    public var sample: Animation? { reduced ? nil : .easeInOut(duration: 0.21) }
    public var pageTransition: AnyTransition {
        reduced ? .identity : .opacity.combined(with: .offset(y: 5))
    }
}

extension EnvironmentValues {
    public var islandMotion: IslandMotion { IslandMotion(reduced: accessibilityReduceMotion) }
}

/// 模块声明交互类型和触发动画的值，面板选择动画曲线。
public enum MotionKind {
    case feedback, layout, sample
}

private struct StateMotion<Value: Equatable>: ViewModifier {
    @Environment(\.islandMotion) private var motion
    let kind: MotionKind
    let value: Value
    func body(content: Content) -> some View {
        let animation: Animation? = switch kind {
        case .feedback: motion.feedback
        case .layout: motion.resize
        case .sample: motion.sample
        }
        content.animation(animation, value: value)
    }
}

extension View {
    public func animateChange<Value: Equatable>(_ kind: MotionKind, for value: Value) -> some View {
        modifier(StateMotion(kind: kind, value: value))
    }
}

public struct IslandPressStyle: ButtonStyle {
    public init() {}
    @Environment(\.islandMotion) private var motion
    @Environment(\.isEnabled) private var enabled

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(enabled ? (configuration.isPressed ? 0.76 : 1) : 0.45)
            .scaleEffect(configuration.isPressed && !motion.reduced ? 0.965 : 1)
            .animation(motion.press, value: configuration.isPressed)
    }
}
