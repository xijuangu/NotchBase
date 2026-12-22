import SwiftUI

struct ModuleCardView: View {
    let module: any NotchModule
    let registry: ModuleRegistry
    // 卡片只转发操作。图钉等会话变化由实际读取状态的子视图观察。
    let session: PanelSession

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(module.title, systemImage: module.icon)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white.opacity(0.72))
                .accessibilityAddTraits(.isHeader)
            module.makeExpandedView()
                .environment(ModuleAction.perform, {
                    [weak session, weak registry, id = module.id, activation = registry.activationIDs[module.id]] action in
                    guard let activation, registry?.activationIDs[id] == activation else { return false }
                    return session?.performAction(id, action) ?? false
                })
        }
        .padding(13)
        .frame(maxWidth: .infinity, alignment: .leading)
        // 在卡片自身坐标中一次绘制底色与描边。父级伸缩仅裁切整张卡片，
        // 避免快速切换高度时背景和内容沿用不同的裁切范围。
        .background {
            Canvas { context, size in
                let rect = CGRect(origin: .zero, size: size)
                let shape = RoundedRectangle(cornerRadius: 15)
                context.fill(shape.path(in: rect), with: .color(Color(white: 0.083)))
                context.stroke(shape.inset(by: 0.5).path(in: rect), with: .color(.white.opacity(0.075)), lineWidth: 1)
            }
            .allowsHitTesting(false)
        }
        .geometryGroup()
    }
}
