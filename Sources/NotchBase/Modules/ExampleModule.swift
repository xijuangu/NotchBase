import SwiftUI

/// 最小模块示例，通过设置启用。
@MainActor
final class ExampleModule: NotchModule {
    let id = "example"
    let title = "示例模块"
    let icon = "sparkles"
    let isEnabledByDefault = false

    func makeExpandedView() -> AnyView {
        AnyView(
            HStack(spacing: 10) {
                Image(systemName: "hand.wave.fill")
                    .font(.system(size: 18))
                    .foregroundStyle(.mint)
                VStack(alignment: .leading, spacing: 2) {
                    Text("你好，NotchBase")
                        .font(.system(size: 13, weight: .medium))
                    Text("试试在设置中调整这张卡片的位置")
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.6))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        )
    }

    func makeCompactLeadingView() -> AnyView? {
        AnyView(
            Image(systemName: "sparkles")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.mint)
        )
    }
}
