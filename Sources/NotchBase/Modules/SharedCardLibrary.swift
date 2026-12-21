import Foundation
import Combine

/// 保存用户确认的卡片内容。恢复时按导入规则重新校验。
@MainActor
final class SharedCardLibrary: ObservableObject {
    struct Review: Identifiable {
        let id = UUID()
        let card: SharedCard
        let prior: SharedCard?
        var installed: Bool { card == prior }
    }

    private static let key = "modules.sharedCards.v1"
    private let defaults: UserDefaults
    private let registry: ModuleRegistry
    private var records: [String: Data]
    @Published private(set) var reading = false
    @Published var review: Review?
    @Published var error: String?
    @Published var installedID: String?

    init(registry: ModuleRegistry, defaults: UserDefaults = .standard) {
        self.registry = registry
        self.defaults = defaults
        records = defaults.dictionary(forKey: Self.key)?.compactMapValues { $0 as? Data } ?? [:]
    }

    func restore() {
        for id in records.keys.sorted().prefix(24) {
            guard let data = records[id], let card = try? SharedCard.parse(data), card.moduleID == id else { continue }
            registry.register(SharedCardModule(card: card))
        }
    }

    @discardableResult
    func open(_ urls: [URL]) -> Bool {
        guard review == nil, !reading else { return false }
        guard urls.count == 1, let url = urls.first else {
            error = "请每次打开一个 .notchmodule 文件。"
            return false
        }
        error = nil
        reading = true
        Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                return Result { try SharedCard.read(url) }
            }.value
            guard let self else { return }
            reading = false
            do { inspect(try result.get()) }
            catch { self.error = error.localizedDescription }
        }
        return true
    }

    func inspect(_ card: SharedCard) {
        guard review == nil, !reading else { return }
        error = nil
        let matching = registry.modules.first { $0.id == card.moduleID }
        let old = (matching as? SharedCardModule)?.card
        if let old {
            guard card.author == old.author else {
                error = "新文件与已安装卡片的署名不同。请先向分享者核对来源。"
                return
            }
            guard card.version > old.version || card == old else {
                error = "已安装第 \(old.version) 版。请向分享者索取更新的版本。"
                return
            }
        } else {
            guard matching == nil else { error = "已有模块使用这个标识，请联系分享者更换标识。"; return }
            guard records.count < 24 || records[card.moduleID] != nil else {
                error = "最多安装 24 张共享卡片，请先移除暂时不用的卡片。"
                return
            }
        }
        review = Review(card: card, prior: old)
    }

    /// 安装用户刚刚预览过的内容，避免预览后源文件被替换。
    @discardableResult
    func confirm(_ request: Review) -> Bool {
        guard request.id == review?.id, !request.installed else { return false }
        let card = request.card
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(card), (try? SharedCard.parse(data)) == card else {
            review = nil
            error = "卡片内容校验失败，请向分享者索取新副本。"
            return false
        }
        let current = registry.modules.first { $0.id == card.moduleID }
        let module = SharedCardModule(card: card)
        if let old = current as? SharedCardModule, let prior = request.prior, prior == old.card,
           registry.detach(old, replacingWith: module) {
            // 替换实例时保留停用状态和当前页面。
        } else if current == nil, request.prior == nil, registry.register(module) {
            registry.setEnabled(true, for: module)
            registry.saveOrder()
        } else {
            review = nil
            error = "模块列表已发生变化。请重新导入并确认。"
            return false
        }
        records[module.id] = data
        defaults.set(records, forKey: Self.key)
        review = nil
        installedID = module.id
        return true
    }

    func remove(_ module: SharedCardModule, from layout: PageLayout) {
        guard registry.detach(module) else { return }
        layout.forget(module.id)
        records.removeValue(forKey: module.id)
        defaults.set(records, forKey: Self.key)
        if review?.card.moduleID == module.id { review = nil }
        if installedID == module.id { installedID = nil }
    }
}
