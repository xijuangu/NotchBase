import NotchBaseSDK
import SwiftUI

@main
struct TransferChecks {
    @MainActor
    static func main() {
        let transfer = TransferModule()
        let card = ModuleSpace(surface: .card, available: CGSize(width: 480, height: 420))
        precondition(transfer.idealSize(in: card) == ModuleSize(width: 560, height: 128))
        for width: CGFloat in [354, 480, 560] {
            let size = CGSize(width: width, height: width < 440 ? 145 : 128)
            transfer.layoutDidChange(ModuleAllocation(space: card, size: size))
            let view = NSHostingView(rootView: transfer.makeExpandedView().frame(width: width))
            precondition(view.fittingSize.height == size.height, "传输卡片应在 \(width) 点时适配内容")
        }
        let available = CGSize(width: 101, height: 21)
        let indicator = ModuleCompactLayout.resolve(provider: transfer, surface: .indicator, noticeID: nil,
                                                   available: available, split: true,
                                                   left: CGSize(width: 16, height: 16), right: nil, spacing: 0)
        precondition(indicator.left == CGSize(width: 98, height: 18))
        indicator.deliver(to: transfer)
        precondition(transfer.makeCompactLeadingView() != nil)
        let host = ExampleHost()
        transfer.connect(to: host)
        transfer.start()
        precondition(host.events.first?.right?.value == "68%")
        transfer.advance()
        precondition(host.events.count == 1 && host.events.first?.right?.progress == 0.9)
        transfer.finish()
        precondition(host.events.count == 2 && host.events.first?.right?.value == "100%")
        precondition(host.events.last?.left?.text == "下载完成" && transfer.percent == 100)
        transfer.activationDidChange(isActive: false)
        transfer.start()
        precondition(host.events.count == 2)
    }
}

@MainActor
private final class ExampleHost: ModuleHost, CompactNoticeHost {
    var events: [CompactNotice] = []
    func reveal(for duration: Duration) -> Bool { false }
    func presentEditor(title: String, content: AnyView) -> Bool { false }
    func dismissEditor() {}

    func post(_ notice: CompactNotice) -> (any CompactNoticeTicket)? {
        events.append(notice)
        return Ticket(self, events.count - 1)
    }

    private final class Ticket: CompactNoticeTicket {
        let id = UUID()
        let host: ExampleHost
        let index: Int
        init(_ host: ExampleHost, _ index: Int) { self.host = host; self.index = index }
        func update(side: NoticeSide, value: String?, progress: Double?) -> Bool {
            guard let next = host.events[index].updating(side: side, value: value, progress: progress) else { return false }
            host.events[index] = next
            return true
        }
        func cancel() -> Bool { false }
    }
}
