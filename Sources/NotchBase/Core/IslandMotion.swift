import SwiftUI

/// 岛的动效由外壳统一控制。模块不需要感知窗口状态、过渡时长或是否减弱动态效果。
struct IslandMotion: Equatable {
    let reduced: Bool

    var openingDuration: TimeInterval { reduced ? 0.13 : 0.36 }
    var closingDuration: TimeInterval { reduced ? 0.12 : 0.30 }
    var conversionDuration: TimeInterval { reduced ? 0.12 : 0.30 }
    var residueDuration: TimeInterval { reduced ? 0.03 : 0.05 }
    var feedbackDuration: TimeInterval { reduced ? 0.08 : 0.16 }

    private func appear(_ duration: TimeInterval) -> Animation {
        reduced ? .easeOut(duration: duration)
            : .timingCurve(0.24, 0.70, 0.24, 1, duration: duration)
    }

    var opening: Animation { appear(openingDuration) }
    var conversion: Animation { appear(conversionDuration) }
    var closing: Animation {
        reduced ? .easeIn(duration: closingDuration)
            : .timingCurve(0.32, 0, 0.20, 1, duration: closingDuration)
    }
    var page: Animation? { reduced ? nil : appear(0.22) }
    var feedback: Animation { appear(feedbackDuration) }
    var resize: Animation? { reduced ? nil : .smooth(duration: 0.26) }
    var press: Animation? { reduced ? nil : .easeOut(duration: 0.105) }
    var sample: Animation? { reduced ? nil : .easeInOut(duration: 0.21) }
    var pageTransition: AnyTransition {
        reduced ? .identity : .opacity.combined(with: .offset(y: 5))
    }
    var promptTransition: AnyTransition {
        reduced ? .opacity : .opacity.combined(with: .scale(scale: 0.96, anchor: .top))
    }

    @MainActor static var current: Self {
        Self(reduced: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
    }
}

extension EnvironmentValues {
    var islandMotion: IslandMotion { IslandMotion(reduced: accessibilityReduceMotion) }
}

/// 只有标记的值变化时才动画。模块选择交互类型，不依赖具体曲线、控制器和窗口。
enum MotionKind {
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
    func animateChange<Value: Equatable>(_ kind: MotionKind, for value: Value) -> some View {
        modifier(StateMotion(kind: kind, value: value))
    }
}

struct IslandPressStyle: ButtonStyle {
    @Environment(\.islandMotion) private var motion
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(enabled ? (configuration.isPressed ? 0.76 : 1) : 0.45)
            .scaleEffect(configuration.isPressed && !motion.reduced ? 0.965 : 1)
            .animation(motion.press, value: configuration.isPressed)
    }
}
