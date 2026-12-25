import SwiftUI
#if canImport(NotchBaseSDK)
import NotchBaseSDK
#endif

enum QuotaInterval {
    static let seconds = [0, 15, 30, 60, 120, 180, 300, 600, 900, 1800, 3600]

    static func label(_ seconds: Int) -> String {
        if seconds == 0 { return "手动" }
        return seconds < 60 ? "每 \(seconds) 秒" : "每 \(seconds / 60) 分钟"
    }
}

enum QuotaWidth: String, CaseIterable {
    case automatic, compact, wide

    var title: String {
        switch self {
        case .automatic: "自动"
        case .compact: "精简"
        case .wide: "宽敞"
        }
    }
}

private struct AIQuotaPreferences: Codable, Equatable {
    struct Level: Codable, Equatable {
        var unit: AIQuotaUnit
        var low: Bool
    }
    var accounts: [AIQuotaAccount] = []
    var selectedID: UUID?
    var refreshMinutes = 15
    // 旧配置仍按分钟读取。秒级档在旧版本中回退到手动。
    var subminuteSeconds: Int?
    var indicatorWidth: String?
    var refreshSeconds: Int {
        get { subminuteSeconds ?? refreshMinutes * 60 }
        set {
            refreshMinutes = newValue / 60
            subminuteSeconds = (1..<60).contains(newValue) ? newValue : nil
        }
    }
    var rotates = false
    var levels: [UUID: Level] = [:]

    var validated: Self {
        var result = self
        if !(0...60).contains(refreshMinutes) || !QuotaInterval.seconds.contains(refreshSeconds) {
            result.refreshSeconds = 900
        }
        var seen = Set<UUID>(), hasCodex = false
        result.accounts = Array(accounts.filter { account in
            guard seen.insert(account.id).inserted else { return false }
            if account.provider != .codex { return true }
            guard !hasCodex else { return false }
            hasCodex = true
            return true
        }.prefix(6))
        return result
    }
}

struct AIQuotaStatus {
    var result: AIQuotaResult?
    var updated: Date?
    var attempted: Date?
    var issue: AIQuotaIssue?
    var loading = false
}

@MainActor
protocol AIQuotaClock: AnyObject {
    var now: Date { get }
    func schedule(at date: Date, _ action: @escaping @MainActor () -> Void)
    func cancel()
}

@MainActor
private final class AIQuotaSystemClock: AIQuotaClock {
    private var timer: Task<Void, Never>?
    var now: Date { Date() }
    func schedule(at date: Date, _ action: @escaping @MainActor () -> Void) {
        cancel()
        let delay = max(0, date.timeIntervalSince(now))
        timer = Task {
            do { try await Task.sleep(for: .seconds(delay), tolerance: .milliseconds(200)) }
            catch { return }
            if !Task.isCancelled { action() }
        }
    }
    func cancel() { timer?.cancel(); timer = nil }
    deinit { timer?.cancel() }
}

@MainActor
final class AIQuotaModule: ObservableObject, ConfigurableModule, CompactNoticeProviding,
                           ModuleActionProviding, ModuleLayoutProviding {
    let id = "dev.notchbase.ai-quota"
    let title = "AI 额度"
    let summary = "查看账户余额、剩余用量和重置时间"
    let icon = "gauge.with.dots.needle.67percent"
    let isEnabledByDefault: Bool

    private weak var host: (any ModuleHost)?
    private let store: ModuleSettingsStore<AIQuotaPreferences>
    private let vault: any AIQuotaVault
    private let client: AIQuotaClient
    private let clock: any AIQuotaClock
    private var pending: [(id: UUID, manual: Bool)] = []
    private var running = [UUID: Task<Void, Never>]()
    @Published private var statuses = [UUID: AIQuotaStatus]()
    private var updating = false
    @Published private var options: AIQuotaPreferences
    private var active = false
    private var visible = false
    private var rotateAt: Date?
    @Published private var rotatingID: UUID?
    @Published private(set) var twoColumns = false

    init(defaults: UserDefaults = .standard, enabledByDefault: Bool = true,
         vault: any AIQuotaVault = AIQuotaKeychain(), client: AIQuotaClient = AIQuotaClient(),
         clock: (any AIQuotaClock)? = nil) {
        self.vault = vault
        self.client = client
        self.clock = clock ?? AIQuotaSystemClock()
        isEnabledByDefault = enabledByDefault
        store = ModuleSettingsStore(id, initial: AIQuotaPreferences(), defaults: defaults)
        options = store.load().validated
    }

    deinit { running.values.forEach { $0.cancel() } }

    var accounts: [AIQuotaAccount] { options.accounts }
    var refreshSeconds: Int { options.refreshSeconds }
    var indicatorWidth: QuotaWidth {
        get { options.indicatorWidth.flatMap(QuotaWidth.init(rawValue:)) ?? .automatic }
        set {
            options.indicatorWidth = newValue == .automatic ? nil : newValue.rawValue
            store.save(options)
        }
    }
    var rotates: Bool { options.rotates && accounts.count > 1 }
    var selectedAccount: AIQuotaAccount? {
        accounts.first { $0.id == (rotatingID ?? options.selectedID) } ?? accounts.first
    }

    func select(_ account: AIQuotaAccount) {
        guard accounts.contains(account) else { return }
        options.selectedID = account.id
        setRotation(false)
    }

    func setRotation(_ enabled: Bool) {
        options.rotates = enabled && accounts.count > 1
        rotatingID = nil
        rotateAt = nil
        store.save(options)
        reschedule()
    }

    func save(_ proposed: AIQuotaAccount, key: String) async throws {
        guard !updating else { throw AIQuotaIssue.saving }
        updating = true
        defer { updating = false }
        var account = proposed
        try account.validate()
        let index = accounts.firstIndex { $0.id == account.id }
        guard index != nil || accounts.count < 6 else { throw AIQuotaIssue.capacity }
        if account.provider == .codex && accounts.contains(where: { $0.provider == .codex && $0.id != account.id }) {
            throw AIQuotaIssue.duplicateCodex
        }
        func taken(_ title: String) -> Bool {
            accounts.contains { other in
                other.id != account.id && (other.title.caseInsensitiveCompare(title) == .orderedSame ||
                    other.shortTitle.caseInsensitiveCompare(title) == .orderedSame)
            }
        }
        if taken(account.title) || taken(account.shortTitle) {
            guard account.name.isEmpty else { throw AIQuotaIssue.duplicateName }
            let base = account.provider == .kimi ? "Kimi" : account.provider.title
            var suffix = 2
            while taken("\(base) \(suffix)") { suffix += 1 }
            account.name = "\(base) \(suffix)"
        }
        if account.auth != .none {
            let reuse = key.isEmpty && index != nil
            let credential = reuse ? try await vault.key(for: account) : key
            try account.validateKey(credential)
            guard ![account.name, account.address, account.path].contains(where: { $0.contains(credential) }) else {
                throw AIQuotaIssue.privateKey
            }
            if !reuse {
                let data = try JSONEncoder().encode(AIQuotaCredential(account, key: key))
                try await vault.put(account.id, data: data)
            }
        } else if let index, accounts[index].auth != .none {
            try await vault.remove(account.id)
        }
        clear(account.id)
        if let index, accounts[index].threshold != account.threshold ||
            accounts[index].unit != account.unit || accounts[index].path != account.path ||
            accounts[index].endpoint != account.endpoint || !key.isEmpty { options.levels[account.id] = nil }
        if let index { options.accounts[index] = account } else { options.accounts.append(account) }
        store.save(options)
        reschedule()
    }

    func disconnect(_ account: AIQuotaAccount) async throws {
        guard !updating else { throw AIQuotaIssue.saving }
        guard let stored = accounts.first(where: { $0.id == account.id }) else { return }
        updating = true
        defer { updating = false }
        if stored.auth != .none { try await vault.remove(account.id) }
        clear(account.id)
        options.levels[account.id] = nil
        options.accounts.removeAll { $0.id == account.id }
        if options.selectedID == account.id { options.selectedID = nil }
        if rotatingID == account.id || accounts.count < 2 { rotatingID = nil }
        if accounts.count < 2 { options.rotates = false }
        store.save(options)
        reschedule()
    }

    func connect(to host: any ModuleHost) { self.host = host }
    func activationDidChange(isActive: Bool) {
        active = isActive
        if !active {
            visible = false
            rotatingID = nil
            pending.removeAll()
            running.values.forEach { $0.cancel() }
            running.removeAll()
            statuses.removeAll()
        }
        reschedule()
    }
    func panelVisibilityDidChange(isVisible: Bool) {
        guard active, visible != isVisible else { return }
        visible = isVisible
        reschedule()
    }
    func restoreDefaults() {
        guard !updating else { return }
        pending.removeAll()
        running.values.forEach { $0.cancel() }
        running.removeAll()
        statuses.removeAll()
        rotatingID = nil
        var preserved = accounts
        for index in preserved.indices { preserved[index].threshold = nil }
        options = AIQuotaPreferences(accounts: preserved)
        store.save(options)
        reschedule()
    }

    func setRefreshSeconds(_ seconds: Int) {
        guard QuotaInterval.seconds.contains(seconds), seconds != refreshSeconds else { return }
        options.refreshSeconds = seconds
        store.save(options)
        reschedule()
    }

    private func reschedule() {
        clock.cancel()
        guard active else { rotateAt = nil; return }
        let now = clock.now
        if rotates && visible {
            if let next = rotateAt, next <= now,
               let index = accounts.firstIndex(where: { $0.id == selectedAccount?.id }) {
                rotatingID = accounts[(index + 1) % accounts.count].id
                rotateAt = nil
            }
            rotateAt = rotateAt ?? now.addingTimeInterval(10)
        } else {
            rotateAt = nil
        }
        var wake = rotateAt
        for account in accounts {
            let state = status(account)
            guard !state.loading else { continue }
            if refreshSeconds == 0 {
                // Refresh the visible status at expiry without starting a service request.
                if visible, state.issue == nil, let reset = state.result?.nextReset {
                    if reset > now { wake = min(wake ?? reset, reset) }
                    else { statuses[account.id]?.issue = .expired }
                }
                continue
            }
            guard visible || account.threshold != nil else { continue }
            // 失败时降低自动重试频率，手动刷新仍可立即执行。
            let minimum = state.issue == .rateLimited ? 300 : (state.issue == nil ? 0 : 60)
            var next = state.attempted?.addingTimeInterval(Double(max(refreshSeconds, minimum))) ?? now
            if state.issue == nil, let reset = state.result?.nextReset { next = min(next, reset) }
            if next <= now { refresh(account, manual: false) }
            else { wake = min(wake ?? next, next) }
        }
        if let wake { clock.schedule(at: wake) { [weak self] in self?.reschedule() } }
    }

    private func notify(_ account: AIQuotaAccount, result: AIQuotaResult) {
        guard let limit = account.threshold, let value = result.summary else { return }
        let previous = options.levels[account.id]
        let level = AIQuotaPreferences.Level(unit: value.unit, low: value.amount <= limit)
        guard previous != level else { return }
        options.levels[account.id] = level
        store.save(options)
        guard level.low || previous?.unit == level.unit else { return }
        let title = account.title + (level.low ? " 额度偏低" : " 额度已恢复")
        let notice = CompactNotice(left: .init(icon: level.low ? .warning : .check, text: title),
                                   right: .init(text: value.text))
        (host as? any CompactNoticeHost)?.post(notice)
    }

    func status(_ account: AIQuotaAccount) -> AIQuotaStatus { statuses[account.id] ?? AIQuotaStatus() }

    func isStale(_ account: AIQuotaAccount) -> Bool {
        let state = status(account)
        guard let updated = state.updated else { return false }
        if state.issue != nil || (state.result?.nextReset ?? .distantFuture) <= clock.now { return true }
        let lifetime = refreshSeconds == 0 ? 3600 : refreshSeconds
        return !state.loading && clock.now.timeIntervalSince(updated) >= Double(lifetime)
    }

    func refresh(_ account: AIQuotaAccount, manual: Bool = true) {
        guard active, accounts.contains(account), !status(account).loading else { return }
        statuses[account.id, default: AIQuotaStatus()].loading = true
        pending.append((account.id, manual))
        startPending()
    }

    private func clear(_ id: UUID) {
        running.removeValue(forKey: id)?.cancel()
        pending.removeAll { $0.id == id }
        statuses[id] = nil
        startPending()
    }

    private func startPending() {
        while active && running.count < 2 && !pending.isEmpty {
            let (id, manual) = pending.removeFirst()
            guard let account = accounts.first(where: { $0.id == id }) else { continue }
            guard manual || (refreshSeconds > 0 && (visible || account.threshold != nil)) else {
                statuses[id]?.loading = false
                continue
            }
            running[id] = Task { [weak self, client, vault] in
                let result: Result<AIQuotaResult, AIQuotaIssue>
                do {
                    let key = try await vault.key(for: account)
                    try Task.checkCancellation()
                    result = .success(try await client.read(account, key: key))
                } catch { result = .failure((error as? AIQuotaIssue) ?? .network) }
                guard !Task.isCancelled, let self, active, accounts.contains(account) else { return }
                running[id] = nil
                var state = status(account)
                state.loading = false
                state.attempted = clock.now
                switch result {
                case .success(let data) where (data.nextReset ?? .distantFuture) <= clock.now:
                    state.issue = .expired
                case .success(let data):
                    state.result = data
                    state.updated = state.attempted
                    state.issue = nil
                    notify(account, result: data)
                case .failure(let error): state.issue = error
                }
                statuses[id] = state
                startPending()
                reschedule()
            }
        }
    }

    var moduleActions: [ModuleAction] {
        let action = ModuleAction(id: "accounts", title: accounts.isEmpty ? "添加账户" : "管理账户",
                                  icon: accounts.isEmpty ? "plus" : "person.crop.circle") { [weak self] in
            guard let self else { return }
            if accounts.isEmpty {
                let editor = AIQuotaAccountEditor(model: self, account: .init(provider: .kimi)) { [weak self] in
                    self?.host?.dismissEditor()
                }
                host?.presentEditor(title: "添加账户", content: AnyView(editor))
            } else {
                let settings = AIQuotaSettings(model: self).frame(minWidth: 376, idealWidth: 396)
                host?.presentEditor(title: "管理账户", content: AnyView(settings))
            }
        }
        guard !accounts.isEmpty else { return [action] }
        return [action, ModuleAction(id: "refresh", title: "刷新额度", icon: "arrow.clockwise") { [weak self] in
            self?.refreshAll()
        }]
    }

    func refreshAll() { accounts.forEach { refresh($0) } }

    var now: Date { clock.now }

    func idealSize(in space: ModuleSpace) -> ModuleSize {
        switch space.surface {
        case .card: return ModuleSize(width: space.available.width)
        case .indicator:
            let width: CGFloat = switch indicatorWidth {
            case .automatic: space.isSplit ? 96 : 112
            case .compact: 76
            case .wide: 144
            }
            return ModuleSize(width: width, height: 18)
        case .title, .notice: return ModuleSize()
        }
    }
    func layoutDidChange(_ allocation: ModuleAllocation) {
        guard allocation.space.surface == .card else { return }
        let wide = allocation.size.width >= 540
        if twoColumns != wide { twoColumns = wide }
    }
    func makeCompactTrailingView() -> AnyView? { AnyView(AIQuotaIndicator(model: self)) }
    func makeExpandedView() -> AnyView { AnyView(AIQuotaCard(model: self)) }
    func makeSettingsView() -> AnyView { AnyView(AIQuotaSettings(model: self)) }
}
