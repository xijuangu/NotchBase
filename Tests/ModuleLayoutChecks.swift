import NotchBaseSDK
import SwiftUI

@MainActor
private final class Transfer: ModuleLayoutProviding {
    let id = "example.layout"
    let title = "传输助手"
    let icon = "arrow.down"
    var requested = ModuleSize(width: 180, height: 36)
    var allocations = [ModuleAllocation]()

    func makeExpandedView() -> AnyView { AnyView(EmptyView()) }
    func idealSize(in space: ModuleSpace) -> ModuleSize { requested }
    func layoutDidChange(_ allocation: ModuleAllocation) { allocations.append(allocation) }
}

@main
struct ModuleLayoutChecks {
    @MainActor
    static func main() {
        let sample = Transfer()
        let ticket = UUID()
        let wing = CGSize(width: 101, height: 21)
        let text = CGSize(width: 48, height: 16)
        let row = ModuleCompactLayout.resolve(provider: sample, surface: .notice, noticeID: ticket,
                                              available: wing, split: true, left: nil, right: text, spacing: 12)
        row.deliver(to: sample)
        precondition(row.left == nil && row.right == wing && row.size == wing)
        let slot = ModuleSpace(surface: .notice, available: wing, side: .right, isSplit: true, noticeID: ticket)
        precondition(sample.allocations == [ModuleAllocation(space: slot, size: wing)])

        sample.requested = ModuleSize(width: .nan, height: -.infinity)
        precondition(sample.requested.invalidFields == ["width", "height"])
        let invalid = ModuleCompactLayout.resolve(provider: sample, surface: .notice, noticeID: ticket,
                                                  available: wing, left: text, right: nil, spacing: 12)
        precondition(invalid.size == text && invalid.right == nil)
        precondition(ModuleSize(width: 0, height: 18).validated == ModuleSize(height: 18))
        precondition(ModuleSize(width: 68, height: -1).validated == ModuleSize(width: 68))

        sample.requested = ModuleSize(width: 180)
        let title = ModuleCompactLayout.resolve(provider: sample, surface: .title, noticeID: ticket,
                                               available: wing, left: text, right: text, spacing: 12,
                                               leftMinimum: 46, rightMinimum: 50)
        precondition(title.left?.width == 46 && title.right?.width == 50)
        precondition(!title.sequential && title.spacing == 5 && title.size == CGSize(width: 101, height: 16))
        let narrow = ModuleCompactLayout.resolve(provider: sample, surface: .title, noticeID: ticket,
                                                available: wing, left: text, right: text, spacing: 12,
                                                leftMinimum: 52, rightMinimum: 50)
        precondition(narrow.sequential && narrow.spacing == 0 && narrow.left?.width == 101)
        precondition(narrow.size.width == 101 && narrow.right?.width == 101)

        let other = Transfer()
        other.requested = ModuleSize(width: 42, height: 18)
        sample.allocations.removeAll()
        let indicators = ModuleCompactLayout.indicators(left: sample, right: other, available: wing, split: false,
                                                       natural: CGSize(width: 16, height: 16), spacing: 17)
        indicators.deliver(left: sample, right: other)
        precondition(sample.allocations.first?.space.surface == .indicator)
        precondition(sample.allocations.first?.size == CGSize(width: 42, height: 16))
        precondition(other.allocations.first?.size == CGSize(width: 42, height: 18))
        precondition(other.allocations.first?.space.side == .right)
    }
}
