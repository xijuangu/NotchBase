import Foundation

/// 单次展开共享的临时状态。投放定位和拖出保护均独立于用户的图钉及分页偏好。
@MainActor
final class PanelSession: ObservableObject {
    struct RevealRequest: Equatable {
        let moduleID: String
        private let token = UUID()
    }

    @Published var isPinned = false
    @Published var contentLimit: CGFloat = 340
    @Published var isExporting = false
    struct DropPrompt: Equatable {
        let title: String
        let symbol: String
    }

    @Published var dropPrompt: DropPrompt?
    @Published var revealRequest: RevealRequest?
}
