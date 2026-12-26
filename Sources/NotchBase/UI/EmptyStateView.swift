import SwiftUI
#if canImport(NotchBaseSDK)
import NotchBaseSDK
#endif

/// 没有任何已启用模块时的占位内容。
struct EmptyStateView: View {
    let hasOtherPages: Bool
    var hasRegisteredModules: Bool = true
    let onOpenSettings: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "square.dashed")
                .font(.system(size: 20, weight: .light))
                .foregroundStyle(.white.opacity(0.6))
                .frame(width: 44, height: 44)
                .background(Circle().fill(.white.opacity(0.07)))
                .accessibilityHidden(true)

            VStack(spacing: 3) {
                Text(hasRegisteredModules ? (hasOtherPages ? "本页还没有模块" : "还没有启用模块") : "还没有安装模块")
                    .font(.system(size: 13, weight: .medium))
                Text(hasRegisteredModules ? (hasOtherPages ? "点击上方圆点翻页，或在设置中将模块移到本页。" : "在设置中启用模块，或从「已移除」重新添加。") : "在设置中导入共享卡片或原生模块。")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.72))
            }
            .multilineTextAlignment(.center)

            NotchButton(title: "打开设置", action: onOpenSettings)
                .padding(.top, 2)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
    }
}
