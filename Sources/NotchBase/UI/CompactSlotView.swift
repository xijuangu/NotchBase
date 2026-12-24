import SwiftUI
#if canImport(NotchBaseSDK)
import NotchBaseSDK
#endif

enum CompactSide {
    case leading, trailing
}

/// 自动模式沿用模块声明的默认侧，手动选择时可将指示移到另一侧。
@MainActor
struct CompactContent {
    let moduleID: String
    let indicator: AnyView
    private(set) var usesModuleView = true

    /// 只在用户选择、激活实例或屏幕变化时重新分配，数值刷新由指示自己完成。
    static func arrange(registry: ModuleRegistry, settings: AppSettings, session: PanelSession) -> Set<String> {
        let modules = registry.enabledModules
        func module(_ side: CompactSide) -> (any NotchModule)? {
            guard let slot = resolve(modules, settings: settings, side: side), slot.usesModuleView else { return nil }
            return modules.first { $0.id == slot.moduleID }
        }
        let leading = module(.leading), trailing = module(.trailing)
        let left = leading as? any ModuleLayoutProviding, right = trailing as? any ModuleLayoutProviding
        let natural = CGSize(width: 16, height: 16)
        let row = ModuleCompactLayout.indicators(left: left, right: right, available: session.compactAvailable,
                                                split: session.compactSplit, natural: natural, spacing: 17)
        if let size = row.left, size != session.compactLeadingSize { session.compactLeadingSize = size }
        if let size = row.right, size != session.compactTrailingSize { session.compactTrailingSize = size }
        row.deliver(left: left, right: right)
        return Set([leading?.id, trailing?.id].compactMap { $0 })
    }

    static func view(_ module: any NotchModule, side: CompactSide, allowOpposite: Bool) -> AnyView? {
        switch side {
        case .leading:
            return module.makeCompactLeadingView() ?? (allowOpposite ? module.makeCompactTrailingView() : nil)
        case .trailing:
            return module.makeCompactTrailingView() ?? (allowOpposite ? module.makeCompactLeadingView() : nil)
        }
    }

    static func resolve(_ modules: [any NotchModule], settings: AppSettings, side: CompactSide) -> CompactContent? {
        let selected = side == .leading ? settings.leading : settings.trailing
        let opposite = side == .leading ? settings.trailing : settings.leading
        if let selected {
            guard let module = modules.first(where: { $0.id == selected }) else { return nil }
            if let indicator = view(module, side: side, allowOpposite: true) {
                return CompactContent(moduleID: module.id, indicator: indicator)
            }
            let icon = NSImage(systemSymbolName: module.icon, accessibilityDescription: nil) == nil ? "square.grid.2x2" : module.icon
            return CompactContent(moduleID: module.id, indicator: AnyView(Image(systemName: icon)), usesModuleView: false)
        }
        for module in modules where module.id != opposite {
            if let indicator = view(module, side: side, allowOpposite: false) {
                return CompactContent(moduleID: module.id, indicator: indicator)
            }
        }
        return nil
    }
}

struct CompactSlotView: View {
    @ObservedObject var registry: ModuleRegistry
    @ObservedObject var settings: AppSettings
    let side: CompactSide
    @ObservedObject var session = PanelSession()
    var onPress: ((CompactSide) -> Void)?

    private func allocation(_ content: CompactContent?) -> CGSize {
        // 设置缩略图模拟刘海单侧，仅读取理想值，避免干扰正在显示的指示。
        guard onPress == nil, let content, content.usesModuleView,
              let provider = registry.enabledModules.first(where: { $0.id == content.moduleID })
                as? any ModuleLayoutProviding else {
            return side == .leading ? session.compactLeadingSize : session.compactTrailingSize
        }
        let natural = CGSize(width: 16, height: 16)
        let preview = ModuleCompactLayout.resolve(provider: provider, surface: .indicator, noticeID: nil,
            available: CGSize(width: 101, height: 21), split: true,
            left: side == .leading ? natural : nil, right: side == .trailing ? natural : nil, spacing: 0)
        return preview.size
    }

    var body: some View {
        let content = CompactContent.resolve(registry.enabledModules, settings: settings, side: side)
        let size = allocation(content)
        let width = session.compactSplit ? max(session.compactLeadingSize.width, session.compactTrailingSize.width) : size.width
        ZStack {
            if let content {
                content.indicator.id(content.moduleID).transition(.opacity)
            } else if side == .leading {
                NotchMark(width: 10, height: 4)
            } else {
                Image(systemName: "chevron.down").accessibilityLabel("展开面板")
            }
        }
        .animateChange(.feedback, for: content?.moduleID)
        .font(.system(size: 11, weight: .semibold))
        .foregroundStyle(.white.opacity(0.85))
        .frame(width: size.width, height: size.height)
        .clipped()
        // 实际内容各自分配。刘海两翼的外框保持等宽，确保摄像头居中。
        .frame(width: width, alignment: side == .leading ? .trailing : .leading)
        .padding(side == .leading ? .trailing : .leading, 8)
        .onGeometryChange(for: CGSize.self, of: \.size) { _ in session.compactDidResize() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(content.flatMap { slot in
            registry.enabledModules.first { $0.id == slot.moduleID }.map { "查看" + $0.title }
        } ?? "展开面板")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { onPress?(side) }
    }
}
