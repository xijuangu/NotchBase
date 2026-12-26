import SwiftUI

/// 单次展开共享的临时状态。投放定位和拖出保护均独立于用户的图钉及分页偏好。
@MainActor
final class PanelSession: ObservableObject {
    struct RevealRequest: Equatable {
        let moduleID: String
        private let token = UUID()
    }

    var cardVisibility: @MainActor (String, Bool) -> Void = { _, _ in }
    var performAction: @MainActor (String, String) -> Bool = { _, _ in false }

    /// 在预览期间主动点击图钉，接下来就由用户接管面板。
    @Published var isPinned = false {
        didSet { if isPinned != oldValue && isPreviewing { isPreviewing = false } }
    }
    @Published var isPreviewing = false
    @Published var showsRecent = false
    @Published var showsResultBanner = false
    var staysOpen: Bool { isPinned || isPreviewing }
    /// 无刘海的紧凑提示和摄像头下方的结果提醒复用面板画布。
    @Published var floatingCompact = false
    @Published var compactAvailable = CGSize(width: 300, height: 21)
    @Published var compactSplit = false
    @Published var compactLeadingSize = CGSize(width: 16, height: 16)
    @Published var compactTrailingSize = CGSize(width: 16, height: 16)
    var compactOffset: CGFloat {
        compactSplit ? 0 : (compactLeadingSize.width - compactTrailingSize.width) / 2
    }
    var compactDidResize: @MainActor () -> Void = {}
    @Published var contentLimit: CGFloat = 340
    @Published var cardWidthLimit: CGFloat = 600
    @Published var isExporting = false
    struct DropPrompt: Equatable {
        let title: String
        let symbol: String
    }

    @Published var dropPrompt: DropPrompt?
    @Published var revealRequest: RevealRequest?
}
