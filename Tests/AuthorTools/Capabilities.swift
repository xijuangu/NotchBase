import NotchBaseSDK
import SwiftUI

// Each manifest selects one entry from this source. Other classes must not count.
@MainActor
class BasicCard: NotchModule {
    let id = "org.example.hydration"
    let title = "喝水计数"
    let icon = "drop.fill"
    func makeExpandedView() -> AnyView { AnyView(Text(title)) }
}

class ActionCard: BasicCard, ModuleActionProviding {
    var moduleActions: [ModuleAction] { [] }
}

class DropCard: ActionCard, FileDropReceiving {
    func receiveFiles(_ files: [URL]) -> Bool { true }
}

extension DropCard: TextDropReceiving {
    func receiveText(_ text: String) -> Bool { true }
}

protocol Notices: CompactNoticeProviding {}
extension Notices {
    func connect(to host: any ModuleHost) {}
}

protocol Layout: ModuleLayoutProviding {}
extension Layout {
    func idealSize(in space: ModuleSpace) -> ModuleSize { .init() }
    func layoutDidChange(_ allocation: ModuleAllocation) {}
}

final class NoticeCard: BasicCard, Notices {}
final class LayoutCard: BasicCard, Layout {}
final class FullCard: DropCard, Notices, Layout {}
