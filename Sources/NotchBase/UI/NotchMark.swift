import SwiftUI

/// 应用标记：一个圆角胶囊。
struct NotchMark: View {
    var width: CGFloat = 18
    var height: CGFloat = 6

    var body: some View {
        Capsule()
            .fill(
                LinearGradient(
                    colors: [.mint, .cyan],
                    startPoint: .leading,
                    endPoint: .trailing
                )
            )
            .frame(width: width, height: height)
            .accessibilityHidden(true)
    }
}
