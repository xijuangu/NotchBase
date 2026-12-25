import Foundation
#if canImport(NotchBaseSDK)
import NotchBaseSDK

public typealias ConfigurableModule = NotchBaseSDK.ConfigurableModule
public typealias ModuleSettingsStore<Value: Codable & Equatable> = NotchBaseSDK.ModuleSettingsStore<Value>
#endif

/// 随附卡片由 SwiftUI 按底座实际分配的宽度排版。通知和标题仍按内容测量。
@MainActor
protocol AdaptiveCardModule: ModuleLayoutProviding {
    var indicatorWidth: CGFloat { get }
}

extension AdaptiveCardModule {
    var indicatorWidth: CGFloat { 86 }

    func idealSize(in space: ModuleSpace) -> ModuleSize {
        switch space.surface {
        case .card: ModuleSize(width: space.available.width)
        case .indicator: ModuleSize(width: indicatorWidth, height: 18)
        case .notice, .title: ModuleSize()
        }
    }

    func layoutDidChange(_ allocation: ModuleAllocation) {}
}
