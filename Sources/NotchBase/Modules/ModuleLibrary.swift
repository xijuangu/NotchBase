import Foundation
import Combine

/// 文件选择、访达和拖放共用一次预览。数据卡片与原生模块的安装路径分开。
@MainActor
final class ModuleLibrary: ObservableObject {
    struct Review: Identifiable {
        let id = UUID()
        let card: SharedCard
        let prior: SharedCard?
        var installed: Bool { card == prior }
    }

    struct ImportNotice: Equatable {
        let requestID: UUID
        let moduleID: String
        let result: String
    }

    private enum Import: Sendable {
        case shared(SharedCard)
        case plugin(PluginPackage)
    }

    private static let key = "modules.sharedCards.v1"
    private let defaults: UserDefaults
    private let registry: ModuleRegistry
    private var records: [String: Data]
    @Published private(set) var reading = false
    let plugins: PluginStore
    @Published var review: Review?
    @Published var pluginReview: PluginStore.Review?
    var busy: Bool { reading || review != nil || pluginReview != nil }
    @Published var error: String?
    @Published var lastImport: ImportNotice?

    init(registry: ModuleRegistry, defaults: UserDefaults = .standard, pluginDirectory: URL? = nil,
         safeMode: Bool = false, backend: PluginStore.Backend = .system) {
        plugins = PluginStore(registry: registry, defaults: defaults, directory: pluginDirectory,
                              safeMode: safeMode, backend: backend)
        self.registry = registry
        self.defaults = defaults
        records = defaults.dictionary(forKey: Self.key)?.compactMapValues { $0 as? Data } ?? [:]
    }

    func restore() {
        for id in records.keys.sorted().prefix(24) {
            guard let data = records[id], let card = try? SharedCard.parse(data), card.moduleID == id else { continue }
            registry.register(SharedCardModule(card: card))
        }
        plugins.restore()
    }

    @discardableResult
    func open(_ urls: [URL]) -> Bool {
        guard !busy else { return false }
        guard urls.count == 1, let url = urls.first else {
            error = "请一次选择一个文件，支持共享卡片和原生模块。"
            return false
        }
        error = nil
        reading = true
        Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                return Result<Import, Error> {
                    switch url.pathExtension.lowercased() {
                    case "notchmodule": return .shared(try SharedCard.read(url))
                    case "notchplugin": return .plugin(try PluginPackage.read(url))
                    default: throw PluginIssue("请选择共享卡片（.notchmodule）或原生模块（.notchplugin）。")
                    }
                }
            }.value
            guard let self else { return }
            reading = false
            do {
                switch try result.get() {
                case .shared(let card): inspect(card)
                case .plugin(let package): pluginReview = try plugins.inspect(package, filename: url.lastPathComponent)
                }
            }
            catch { self.error = error.localizedDescription }
        }
        return true
    }

    func showPlugin(_ id: String) {
        guard !busy else { return }
        error = nil
        pluginReview = plugins.details(id)
    }

    @discardableResult
    func confirm(_ request: PluginStore.Review, in layout: PageLayout? = nil) -> Bool {
        guard request === pluginReview, request.trusted, !request.installed else { return false }
        do {
            try plugins.install(request)
            pluginReview = nil
            let id = request.receipt.info.id
            if request.prior == nil { layout?.setPageIndex(request.placement, forModuleID: id) }
            let result = if request.restoresOriginal { "已恢复" }
                         else if request.repair { "已重新安装" }
                         else { request.prior == nil ? "已安装" : "已更新" }
            lastImport = ImportNotice(requestID: request.id, moduleID: id, result: result)
            return true
        } catch {
            if !request.showsDiagnostic {
                pluginReview = nil
                self.error = error.localizedDescription
            }
            return false
        }
    }

    func enablePlugin(_ module: any NotchModule) {
        do { try plugins.enable(module) }
        catch { self.error = error.localizedDescription }
    }

    func removePlugin(_ module: any NotchModule, from layout: PageLayout) {
        do { try plugins.remove(module, from: layout) }
        catch { self.error = error.localizedDescription; return }
        error = nil
        if pluginReview?.receipt.info.id == module.id { pluginReview = nil }
        if lastImport?.moduleID == module.id { lastImport = nil }
    }

    func inspect(_ card: SharedCard) {
        guard !busy else { return }
        error = nil
        let matching = registry.modules.first { $0.id == card.moduleID }
        let old = (matching as? SharedCardModule)?.card
        if let old {
            guard card.author == old.author else {
                error = "此卡片的署名与已安装的版本不同，请核对来源。"
                return
            }
            guard card.version > old.version || card == old else {
                error = "已安装第 \(old.version) 版。请向分享者索取更新的版本。"
                return
            }
        } else {
            guard matching == nil else { error = "已有模块使用此标识，请联系分享者更换标识。"; return }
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
            error = "模块列表已变化，请重新导入并确认。"
            return false
        }
        records[module.id] = data
        defaults.set(records, forKey: Self.key)
        review = nil
        lastImport = ImportNotice(requestID: request.id, moduleID: module.id,
                                  result: request.prior == nil ? "已安装" : "已更新")
        return true
    }

    func remove(_ module: SharedCardModule, from layout: PageLayout) {
        guard registry.detach(module) else { return }
        layout.forget(module.id)
        records.removeValue(forKey: module.id)
        defaults.set(records, forKey: Self.key)
        if review?.card.moduleID == module.id { review = nil }
        if lastImport?.moduleID == module.id { lastImport = nil }
    }
}
