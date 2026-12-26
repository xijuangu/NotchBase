import SwiftUI
#if canImport(NotchBaseSDK)
import NotchBaseSDK
#endif

/// 同页只测一次宽度。模块仅申报自己的内容，卡片外框和滚动条由面板预留。
@MainActor
struct PageMeasurement {
    static let cardInset: CGFloat = 13
    let space: ModuleSpace
    let contentWidth: CGFloat
    let frameWidth: CGFloat
    private let heights: [String: CGFloat]

    init(modules: [any NotchModule], tier: PanelWidth, available: CGSize, scrollbar: CGFloat) {
        let inset = 2 * Self.cardInset
        let limit = min(tier.contentLimit, max(0, available.width - scrollbar))
        let bounds = ModuleSpace(surface: .card,
                                 available: CGSize(width: limit, height: max(0, available.height - inset - 24)),
                                 page: CGSize(width: limit + inset, height: available.height))
        var requested = PanelWidth.standard.contentLimit
        var minimums = [String: CGFloat]()
        for module in modules {
            guard let provider = module as? any ModuleLayoutProviding else { continue }
            let size = provider.idealSize(in: bounds).validated
            requested = max(requested, size.width ?? 0)
            if let height = size.height { minimums[module.id] = min(height, bounds.available.height) }
        }
        space = bounds
        contentWidth = min(limit, ceil(requested))
        frameWidth = contentWidth + inset + scrollbar
        heights = minimums
    }

    func minimumHeight(for module: any NotchModule) -> CGFloat? { heights[module.id] }
}

struct ModuleCardView: View {
    let module: any NotchModule
    let registry: ModuleRegistry
    // 卡片只转发操作。图钉等会话变化由实际读取状态的子视图观察。
    let session: PanelSession
    private let space: ModuleSpace?
    private let minimumHeight: CGFloat?

    init(module: any NotchModule, registry: ModuleRegistry, session: PanelSession, measurement: PageMeasurement) {
        self.module = module
        self.registry = registry
        self.session = session
        // 只把本卡需要的尺寸交给 SwiftUI。滚动条改变页面外框时无需重建模块内容。
        space = module is any ModuleLayoutProviding ? measurement.space : nil
        minimumHeight = measurement.minimumHeight(for: module)
    }

    @ViewBuilder
    private var content: some View {
        if let space, let provider = module as? any ModuleLayoutProviding {
            module.makeExpandedView()
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: minimumHeight, alignment: .topLeading)
                .onGeometryChange(for: ModuleAllocation.self) { geometry in
                    ModuleAllocation(space: space, size: geometry.size)
                } action: { allocation in
                    if registry.isEnabled(module) { provider.layoutDidChange(allocation) }
                }
        } else {
            module.makeExpandedView()
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(module.title, systemImage: module.icon)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white.opacity(0.72))
                .accessibilityAddTraits(.isHeader)
            content
                .moduleFileDrag(isCurrent: {
                    [weak registry, id = module.id, activation = registry.activationIDs[module.id]] in
                    guard let activation else { return false }
                    return registry?.activationIDs[id] == activation
                }, activity: { [weak session] in session?.isExporting = $0 })
                .environment(ModuleAction.perform, {
                    [weak session, weak registry, id = module.id, activation = registry.activationIDs[module.id]] action in
                    guard let activation, registry?.activationIDs[id] == activation else { return false }
                    return session?.performAction(id, action) ?? false
                })
        }
        .padding(PageMeasurement.cardInset)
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
