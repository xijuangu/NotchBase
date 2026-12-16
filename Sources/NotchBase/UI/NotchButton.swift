import SwiftUI

/// 面板里的胶囊按钮。
struct NotchButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(title, action: action)
            .buttonStyle(NotchButtonStyle())
    }
}

private struct NotchButtonStyle: ButtonStyle {
    @Environment(\.islandMotion) private var motion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(.white.opacity(0.92))
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .background(HoverCapsule(isPressed: configuration.isPressed))
            .contentShape(Capsule())
            .scaleEffect(configuration.isPressed && !motion.reduced ? 0.97 : 1)
            .animation(motion.press, value: configuration.isPressed)
    }
}

private struct HoverCapsule: View {
    let isPressed: Bool

    @State private var isHovering = false

    var body: some View {
        Capsule()
            .fill(.white.opacity(isPressed ? 0.2 : (isHovering ? 0.14 : 0.09)))
            .onHover { isHovering = $0 }
            .animateChange(.feedback, for: isHovering)
    }
}
