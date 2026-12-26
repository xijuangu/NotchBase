import NotchBaseSDK
import SwiftUI

@main
struct TransferChecks {
    @MainActor
    static func main() {
        let suite = "TransferChecks." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let transfer = TransferModule(defaults: defaults)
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
        precondition(host.kinds == [.progress] && host.events.first?.right?.value == "68%",
                     "进度应使用显式分类")
        transfer.advance()
        precondition(host.events.count == 1 && host.events.first?.right?.progress == 0.9)
        transfer.finish()
        precondition(host.kinds == [.progress, .result] && host.events.first?.right?.value == "100%")
        precondition(host.events.last?.accessibilityLabel == "下载完成，182 MB")
        precondition(host.events.last?.left?.text == "下载完成" && transfer.percent == 100)
        let settings: any ConfigurableModule = transfer
        _ = settings.makeSettingsView()
        precondition(transfer.openSettings() && host.settingsRequests == 1)
        transfer.showSize = false
        let reopened = TransferModule(defaults: defaults)
        reopened.connect(to: host)
        reopened.start()
        reopened.finish()
        precondition(host.kinds.suffix(2) == [.progress, .result])
        precondition(host.events.last?.accessibilityLabel == "下载完成")
        settings.restoreDefaults()
        precondition(TransferModule(defaults: defaults).showSize)
        transfer.activationDidChange(isActive: false)
        transfer.start()
        precondition(host.events.count == 4 && !transfer.openSettings() && host.settingsRequests == 1)
    }
}

@MainActor
private final class ExampleHost: ModuleSettingsHost, CompactNoticeDelivery {
    var events: [CompactNotice] = []
    var kinds: [NoticeKind?] = []
    var settingsRequests = 0
    func requestSettings() -> Bool { settingsRequests += 1; return true }
    func reveal(for duration: Duration) -> Bool { false }
    func presentEditor(title: String, content: AnyView) -> Bool { false }
    func dismissEditor() {}

    func post(_ notice: CompactNotice) -> (any CompactNoticeTicket)? {
        kinds.append(nil)
        events.append(notice)
        return Ticket(self, events.count - 1)
    }

    func post(_ notice: CompactNotice, kind: NoticeKind) -> (any CompactNoticeTicket)? {
        kinds.append(kind)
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
