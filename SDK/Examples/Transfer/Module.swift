import NotchBaseSDK
import SwiftUI

/// 所有数据均为示例。按按钮推进一次，无需网络或后台计时器。
@MainActor
final class TransferModule: ModuleLayoutProviding, CompactNoticeProviding, ConfigurableModule, ObservableObject {
    let id = "org.example.transfer"
    let title = "传输助手"
    let icon = "arrow.down.circle"
    let summary = "演示传输进度、紧凑通知和自适应排版"
    @Published private(set) var percent = 68
    @Published private(set) var width: CGFloat = 354
    @Published private(set) var indicatorWidth: CGFloat = 16
    @Published var showSize: Bool {
        didSet { settings.save(showSize) }
    }
    private let settings: ModuleSettingsStore<Bool>
    private weak var host: (any ModuleHost)?
    private var notices: (any CompactNoticeDelivery)? { host as? any CompactNoticeDelivery }
    private var ticket: (any CompactNoticeTicket)?

    init(defaults: UserDefaults = .standard) {
        settings = ModuleSettingsStore(id, initial: true, defaults: defaults)
        showSize = settings.load()
    }

    func connect(to host: any ModuleHost) { self.host = host }

    @discardableResult
    func openSettings() -> Bool {
        (host as? any ModuleSettingsHost)?.requestSettings() == true
    }

    func makeSettingsView() -> AnyView { AnyView(TransferSettings(module: self)) }
    func restoreDefaults() { showSize = settings.initial }

    func activationDidChange(isActive: Bool) {
        if !isActive { ticket = nil; host = nil }
    }

    func start() {
        percent = 68
        ticket?.cancel()
        ticket = notices?.post(.init(left: .init(icon: .download, text: "下载中"),
                                     right: .init(value: "68%", progress: 0.68)), kind: .progress)
    }

    func advance() {
        guard percent < 90 else { return }
        percent = 90
        ticket?.update(side: .right, value: "90%", progress: 0.9)
    }

    func finish() {
        guard percent < 100 else { return }
        percent = 100
        ticket?.update(side: .right, value: "100%", progress: 1)
        ticket = nil
        notices?.post(.init(left: .init(icon: .check, text: "下载完成"),
                            right: showSize ? .init(value: "182 MB") : nil), kind: .result)
    }

    func idealSize(in space: ModuleSpace) -> ModuleSize {
        switch space.surface {
        case .card: ModuleSize(width: 560, height: 128)
        case .indicator: ModuleSize(width: 98, height: 18)
        case .notice: ModuleSize(width: space.side == .left ? 120 : 96)
        case .title: ModuleSize()
        }
    }

    func layoutDidChange(_ allocation: ModuleAllocation) {
        let value = allocation.size.width
        switch allocation.space.surface {
        case .card where width != value: width = value
        case .indicator where indicatorWidth != value: indicatorWidth = value
        default: break
        }
    }

    func makeExpandedView() -> AnyView { AnyView(TransferCard(module: self)) }
    func makeCompactLeadingView() -> AnyView? { AnyView(TransferIndicator(module: self)) }
}

private struct TransferSettings: View {
    @ObservedObject var module: TransferModule

    var body: some View {
        Toggle("完成提醒显示文件大小", isOn: $module.showSize)
    }
}

private struct TransferIndicator: View {
    @ObservedObject var module: TransferModule
    var body: some View {
        HStack(spacing: 5) {
            if module.indicatorWidth < 36 {
                Image(systemName: module.icon)
            } else {
                if module.indicatorWidth >= 78 {
                    ModuleUI.progress(Double(module.percent) / 100, label: "传输进度")
                }
                Text("\(module.percent)%").monospacedDigit().fixedSize()
            }
        }
    }
}

private struct TransferCard: View {
    @ObservedObject var module: TransferModule
    private var narrow: Bool { module.width < 440 }

    var body: some View {
        VStack(spacing: 10) {
            row("演示片段.mov", size: "182 MB", percent: module.percent)
            row("封面插图.png", size: "8.4 MB", percent: 100)
            HStack(spacing: 6) {
                ModuleUI.actionButton("传输设置") { module.openSettings() }
                Spacer()
                ModuleUI.actionButton("模拟下载", primary: true, action: module.start)
                ModuleUI.actionButton("推进至 90%", action: module.advance).disabled(module.percent >= 90)
                ModuleUI.actionButton("完成下载", action: module.finish).disabled(module.percent == 100)
            }
        }
        .font(.system(size: 12))
        .frame(maxWidth: .infinity, minHeight: narrow ? 145 : 128)
    }

    private func row(_ name: String, size: String, percent: Int) -> some View {
        VStack(spacing: 6) {
            HStack(spacing: 10) {
                Text(name).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(size).foregroundStyle(.secondary)
                if !narrow {
                    ModuleUI.progress(Double(percent) / 100, label: name).frame(width: 82)
                    Text(percent == 100 ? "已完成" : "2.4 MB/s").frame(width: 65)
                    if module.width >= 530 {
                        Text(percent == 100 ? "—" : "剩余 \(Int(ceil(182 * Double(100 - percent) / 240))) 秒")
                            .foregroundStyle(.secondary).frame(width: 74)
                    }
                }
                Text("\(percent)%").monospacedDigit().frame(width: 40, alignment: .trailing)
            }
            if narrow { ModuleUI.progress(Double(percent) / 100, label: name) }
        }.frame(minHeight: narrow ? 46 : 36)
    }
}
