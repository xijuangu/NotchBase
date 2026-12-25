import SwiftUI
#if canImport(NotchBaseSDK)
import NotchBaseSDK
#endif

private extension AIQuotaAccount {
    var shortTitle: String {
        if !name.isEmpty { return name }
        switch provider {
        case .kimi: return "Kimi"
        case .custom: return "API"
        default: return provider.title
        }
    }
}

struct AIQuotaIndicator: View {
    @ObservedObject var model: AIQuotaModule
    var body: some View {
        if let account = model.selectedAccount {
            let state = model.status(account)
            let stale = state.issue != nil || model.isStale(account)
            HStack(spacing: 4) {
                Text(account.shortTitle).foregroundStyle(.white.opacity(0.78))
                if stale {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                } else if let value = state.result?.summary {
                    let low = account.threshold.map { value.amount <= $0 } ?? false
                    Text(value.text).monospacedDigit()
                        .foregroundStyle(low || state.result?.isAvailable == false ? Color.orange : .mint)
                        .layoutPriority(1)
                } else {
                    Text(state.loading ? "…" : "—")
                }
            }
            .font(.system(size: 11, weight: .semibold))
            .lineLimit(1).minimumScaleFactor(0.78)
        } else {
            Label(model.title, systemImage: model.icon).font(.system(size: 11, weight: .semibold))
        }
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
                ForEach(model.accounts) { account in
                    let selected = model.selectedAccount?.id == account.id
                    Button { model.select(account) } label: {
                        AccountRow(account: account, state: model.status(account), selected: selected,
                                   stale: model.isStale(account), now: model.now)
                    }
                    .buttonStyle(.plain)
                    .help("在紧凑提示中显示「\(account.title)」")
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
                HStack {
                    Button(action: manage) { Label("管理账户", systemImage: "slider.horizontal.3") }
                    Spacer()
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
}

private struct AccountRow: View {
    let account: AIQuotaAccount
    let state: AIQuotaStatus
    let selected: Bool
    let stale: Bool
    let now: Date

    private func time(_ date: Date) -> String {
        let sameDay = Calendar.current.isDate(date, inSameDayAs: now)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = sameDay ? "HH:mm" : "M/d HH:mm"
        return formatter.string(from: date)
    }

    private var label: String {
        if state.loading { return "刷新中…" }
        if let updated = state.updated { return stale ? "上次 \(time(updated))" : "\(time(updated)) 更新" }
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
                Text(label).font(.caption).foregroundStyle(.secondary).monospacedDigit()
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
                        HStack(spacing: 12) {
                            ForEach(result.values, id: \.unit) { value in
                                Text(value.text).monospacedDigit().font(.system(size: 17, weight: .semibold, design: .rounded))
                                    .lineLimit(1).minimumScaleFactor(0.7)
                            }
                            Spacer(minLength: 0)
                            if let available = result.isAvailable {
                                Text(available ? "可用" : "暂不可用").font(.caption)
                                    .foregroundStyle(available ? Color.mint : .orange)
                            }
                        }
                    }
                }
                .opacity(stale ? 0.55 : 1)
            }
            if let issue = state.issue { ModuleUI.status(issue.rawValue, warning: true) }
        }
        .padding(10)
        .frame(minHeight: 42)
        .background(selected ? Color.mint.opacity(0.085) : Color.white.opacity(0.055),
                    in: RoundedRectangle(cornerRadius: 10))
        .contentShape(Rectangle())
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
        return HStack(spacing: 8) {
            Text(name).frame(width: 45, alignment: .leading)
            GeometryReader { proxy in
                Capsule().fill(Color.white.opacity(0.14))
                    .overlay(alignment: .leading) {
                        Capsule().fill(low ? Color.orange : .mint).frame(width: proxy.size.width * remaining)
                    }
            }
            .frame(height: 5).accessibilityHidden(true)
            Text("剩余 \(value.text)").monospacedDigit().fontWeight(.semibold)
                .foregroundStyle(low ? Color.orange : .white).frame(width: 73, alignment: .trailing)
            if let date = value.reset {
                Text("\(time(date)) 重置").foregroundStyle(.secondary).font(.caption)
                    .monospacedDigit().frame(width: 96, alignment: .trailing)
            }
        }
        .font(.system(size: 11, weight: .medium)).lineLimit(1).minimumScaleFactor(0.75)
        .accessibilityElement(children: .combine)
    }
}
