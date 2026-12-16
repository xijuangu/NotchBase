import SwiftUI

/// 示例模块：演示一个模块长什么样。默认不启用，可以在设置里打开。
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
                    Text("你好，我是示例模块")
                        .font(.system(size: 13, weight: .medium))
                    Text("照着这个文件写，就能加上你自己的功能")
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
