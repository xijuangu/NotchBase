import SwiftUI
#if canImport(NotchBaseSDK)
import NotchBaseSDK
typealias IslandMotion = NotchBaseSDK.IslandMotion
#endif

/// 窗口的开合、形态切换和投放提示由面板控制。
extension IslandMotion {
    var openingDuration: TimeInterval { reduced ? 0.13 : 0.36 }
    var closingDuration: TimeInterval { reduced ? 0.12 : 0.30 }
    var conversionDuration: TimeInterval { reduced ? 0.12 : 0.30 }
    var residueDuration: TimeInterval { reduced ? 0.03 : 0.05 }

    var opening: Animation { appear(openingDuration) }
    var conversion: Animation { appear(conversionDuration) }
    var closing: Animation {
        reduced ? .easeIn(duration: closingDuration)
            : .timingCurve(0.32, 0, 0.20, 1, duration: closingDuration)
    }
    var promptTransition: AnyTransition {
        reduced ? .opacity : .opacity.combined(with: .scale(scale: 0.96, anchor: .top))
    }

    @MainActor static var current: Self {
        Self(reduced: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
    }
}
