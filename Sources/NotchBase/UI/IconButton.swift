import SwiftUI

/// 面板标题栏里的圆形图标按钮。
struct IconButton: View {
    let systemName: String
    let accessibilityLabel: String
    var active = false
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 11, weight: .semibold))
                .frame(width: 24, height: 24)
                .background(Circle().fill(active ? Color.mint.opacity(0.17) : .white.opacity(isHovering ? 0.16 : 0.07)))
                .contentShape(Circle())
        }
        .buttonStyle(IslandPressStyle())
        .foregroundStyle(active ? Color.mint : .white.opacity(isHovering ? 1 : 0.75))
        .help(accessibilityLabel)
        .accessibilityLabel(accessibilityLabel)
        .onHover { isHovering = $0 }
        .animateChange(.feedback, for: isHovering)
        .animateChange(.feedback, for: active)
    }
}
