import SwiftUI

enum CompactSide {
    case leading, trailing
}

/// 自动模式沿用模块声明的默认侧，手动选择时可将指示移到另一侧。
@MainActor
struct CompactContent {
    let moduleID: String
    let indicator: AnyView
    private(set) var usesModuleView = true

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
    var onPress: ((CompactSide) -> Void)?

    var body: some View {
        let content = CompactContent.resolve(registry.enabledModules, settings: settings, side: side)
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
        // 两侧始终等宽，避免库横向平移面板。
        .frame(width: 16, height: 16)
        .padding(side == .leading ? .trailing : .leading, 8)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(content.flatMap { slot in
            registry.enabledModules.first { $0.id == slot.moduleID }.map { "查看" + $0.title }
        } ?? "展开面板")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { onPress?(side) }
    }
}
