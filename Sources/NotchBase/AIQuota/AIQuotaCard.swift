import SwiftUI
#if canImport(NotchBaseSDK)
import NotchBaseSDK
#endif

struct AIQuotaIndicator: View {
    @ObservedObject var model: AIQuotaModule
    var body: some View {
        Group {
            if let account = model.selectedAccount {
                let state = model.status(account)
                let stale = state.issue != nil || model.isStale(account)
                let summary = state.result?.summary
                let low = summary.map { item in account.threshold.map { item.amount <= $0 } ?? false } ?? false
                let color: Color = low || state.result?.isAvailable == false || stale ? .orange : .mint
                let label = stale ? "待刷新" : summary?.text ?? (state.loading ? "…" : "—")
                let value = Text(label).monospacedDigit().foregroundStyle(color)
                let name = Text(account.shortTitle).foregroundStyle(.white.opacity(0.84))
                ViewThatFits(in: .horizontal) {
                    if model.indicatorWidth != .compact {
                        HStack(spacing: 6) {
                            if let summary, summary.unit == .percent, !stale, !low {
                                ModuleUI.compactRing(NSDecimalNumber(decimal: summary.amount).doubleValue / 100,
                                                     label: "剩余比例")
                            } else {
                                Image(systemName: stale || low ? "exclamationmark.triangle.fill" : model.icon)
                                    .foregroundStyle(color)
                            }
                            name
                            value
                        }.fixedSize()
                    }
                    HStack(spacing: 4) { name; value }.fixedSize()
                    HStack(spacing: 3) {
                        name.frame(width: model.indicatorWidth == .compact ? 38 : 48, alignment: .leading)
                        value.fixedSize()
                    }
                    value.fixedSize()
                    value.font(.system(size: 11, weight: .semibold).width(.condensed))
                        .minimumScaleFactor(0.75).allowsTightening(true)
                }
                .help(account.title + " · " + (state.issue?.rawValue ?? label))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(account.title)
                .accessibilityValue(label)
            } else {
                ViewThatFits(in: .horizontal) {
                    Label(model.title, systemImage: model.icon).fixedSize()
                    Image(systemName: model.icon)
                }
            }
        }
        .font(.system(size: 12, weight: .semibold, design: .rounded))
        .lineLimit(1)
    }
}

struct AIQuotaCard: View {
    @ObservedObject var model: AIQuotaModule
    @Environment(ModuleAction.perform) private var perform
    @State private var needsSettings = false

    private func manage() { needsSettings = !perform("accounts") }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            if model.accounts.isEmpty {
                HStack(spacing: 12) {
                    Text("连接 Kimi、DeepSeek、Codex 或自定义 API")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    ModuleUI.actionButton("添加账户", primary: true, action: manage)
                }
            } else {
                if model.twoColumns && model.accounts.count > 1 {
                    Grid(alignment: .topLeading, horizontalSpacing: 8, verticalSpacing: 7) {
                        ForEach(Array(stride(from: 0, to: model.accounts.count, by: 2)), id: \.self) { index in
                            GridRow {
                                let pair = model.accounts.dropFirst(index).prefix(2)
                                ForEach(pair) { account in
                                    accountButton(account, paired: pair.count == 2)
                                        .gridCellColumns(pair.count == 1 ? 2 : 1)
                                }
                            }
                        }
                    }
                } else {
                    ForEach(model.accounts) { account in accountButton(account) }
                }
                HStack {
                    Button(action: manage) { Label("管理账户", systemImage: "slider.horizontal.3") }
                    Spacer()
                    Text(QuotaInterval.label(model.refreshSeconds)).foregroundStyle(.secondary)
                    let pending = model.accounts.contains { model.status($0).loading }
                    Button { model.refreshAll() } label: {
                        Label(pending ? "刷新中…" : "刷新", systemImage: "arrow.clockwise")
                    }
                    .disabled(pending)
                }
                .font(.system(size: 11, weight: .medium)).buttonStyle(.plain)
                .foregroundStyle(.white.opacity(0.8)).padding(.horizontal, 4).frame(minHeight: 23)
            }
            if needsSettings { ModuleUI.status("请在模块设置中管理账户") }
        }
    }

    private func accountButton(_ account: AIQuotaAccount, paired: Bool = false) -> some View {
        let selected = model.selectedAccount?.id == account.id
        return Button { model.select(account) } label: {
            AccountRow(account: account, state: model.status(account), selected: selected, paired: paired,
                       stale: model.isStale(account), now: model.now, seconds: (1..<60).contains(model.refreshSeconds))
        }
        .buttonStyle(.plain)
        .help("在紧凑提示中显示「\(account.title)」")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct AccountRow: View {
    let account: AIQuotaAccount
    let state: AIQuotaStatus
    let selected: Bool
    let paired: Bool
    let stale: Bool
    let now: Date
    let seconds: Bool

    private func time(_ date: Date, precise: Bool = false) -> String {
        let sameDay = Calendar.current.isDate(date, inSameDayAs: now)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = sameDay ? (precise ? "HH:mm:ss" : "HH:mm") : "M/d HH:mm"
        return formatter.string(from: date)
    }

    private var label: String {
        if state.loading { return "刷新中…" }
        if let updated = state.updated { return stale ? "上次 \(time(updated, precise: seconds))" : "\(time(updated, precise: seconds)) 更新" }
        return state.issue == nil ? "待刷新" : "查询失败"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Text(account.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                if !account.name.isEmpty {
                    Text(account.provider == .kimi ? "Kimi" : account.provider.title)
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                Text(label).font(.caption).foregroundStyle(.secondary).monospacedDigit().fixedSize()
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 12)).foregroundStyle(selected ? Color.mint : .white.opacity(0.3))
            }
            if let result = state.result {
                Group {
                    if result.values.first?.unit == .percent {
                        ForEach(Array(result.values.enumerated()), id: \.offset) { _, value in
                            window(value)
                        }
                    } else {
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 12) { balances(result) }
                            VStack(alignment: .leading, spacing: 4) { balances(result) }
                        }
                    }
                }
                .opacity(stale ? 0.55 : 1)
            }
            if let issue = state.issue { ModuleUI.status(issue.rawValue, warning: true) }
        }
        .padding(10)
        .frame(maxWidth: .infinity, minHeight: 42, maxHeight: paired ? .infinity : nil, alignment: .topLeading)
        .background(selected ? Color.mint.opacity(0.085) : Color.white.opacity(0.055),
                    in: RoundedRectangle(cornerRadius: 10))
        .contentShape(Rectangle())
    }

    @ViewBuilder private func balances(_ result: AIQuotaResult) -> some View {
        ForEach(result.values, id: \.unit) { value in
            let low = value == result.summary && account.threshold.map { value.amount <= $0 } == true
            Text(value.text).monospacedDigit().font(.system(size: 17, weight: .semibold, design: .rounded))
                .foregroundStyle(low ? Color.orange : .white).lineLimit(1).minimumScaleFactor(0.7)
        }
        if let available = result.isAvailable {
            Spacer(minLength: 0)
            Text(available ? "可用" : "暂不可用").font(.caption)
                .foregroundStyle(available ? Color.mint : .orange)
        }
    }

    private func windowName(_ minutes: Int?) -> String {
        guard let minutes else { return account.provider == .kimi ? "月度" : "剩余" }
        if minutes.isMultiple(of: 1440) { return "\(minutes / 1440) 天" }
        if minutes.isMultiple(of: 60) { return "\(minutes / 60) 小时" }
        return "\(minutes) 分钟"
    }

    private func window(_ value: AIQuotaValue) -> some View {
        let name = windowName(value.minutes)
        let low = account.threshold.map { value.amount <= $0 } ?? false
        let remaining = NSDecimalNumber(decimal: value.amount).doubleValue / 100
        let track = GeometryReader { proxy in
            Capsule().fill(Color.white.opacity(0.14))
                .overlay(alignment: .leading) {
                    Capsule().fill(low ? Color.orange : .mint).frame(width: proxy.size.width * remaining)
                }
        }
        .frame(minWidth: 64).frame(height: 5).accessibilityHidden(true)
        let period = Text(name).frame(minWidth: 45, alignment: .leading)
        let amount = Text(value.minutes == nil && account.provider != .kimi ? value.text : "剩余 \(value.text)")
            .monospacedDigit().fontWeight(.semibold).foregroundStyle(low ? Color.orange : .white)
        let reset = value.reset.map { Text("\(time($0)) 重置").foregroundStyle(.secondary).font(.caption).monospacedDigit() }
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                period
                track
                amount.frame(minWidth: 73, alignment: .trailing)
                reset?.frame(minWidth: 96, alignment: .trailing)
            }
            VStack(spacing: 5) {
                HStack(spacing: 5) {
                    period
                    amount
                    Spacer(minLength: 0)
                    reset
                }
                track
            }
        }
        .font(.system(size: 11, weight: .medium)).lineLimit(1)
        .accessibilityElement(children: .combine)
    }
}
