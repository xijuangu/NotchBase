import Foundation
import SwiftUI

/// 入库依据是用户确认时的完整文件摘要。目录里的其他文件不会触发加载。
@MainActor
final class PluginStore {
    struct Backend {
        let verify: @MainActor (URL) throws -> Void
        // load 会先完成与 verify 相同的格式和签名检查。
        let load: @MainActor (URL) throws -> any NotchModule
        static let system = Backend(verify: NativePluginLoader.verify, load: NativePluginLoader.load)
    }

    struct Receipt: Codable, Equatable {
        let info: PluginPackage.Info
        let filename: String
        let fileHash: String
        var valid: Bool {
            (try? info.validate()) != nil && PluginPackage.validDigest(fileHash) &&
                SharedCard.displayText(filename, limit: 255)
        }
    }

    /// Only stable codes and a confirmed version survive a restart. Private error text
    /// and the source file name never enter the report.
    fileprivate enum Stage: String, Codable {
        case read, verify, load, save, interrupted

        var title: String {
            switch self {
            case .read: "读取文件"
            case .verify: "校验模块"
            case .load: "加载模块"
            case .save: "保存模块"
            case .interrupted: "启动中断"
            }
        }

        var recovery: Recovery {
            switch self {
            case .read, .verify: .reimport
            case .load, .save, .interrupted: .paused
            }
        }
    }

    fileprivate enum Recovery: String, Codable {
        case kept, restored, paused, reimport, notInstalled

        var title: String {
            switch self {
            case .kept: "已保留原版"
            case .restored: "已恢复原版"
            case .paused: "已暂停加载"
            case .reimport: "请重新导入"
            case .notInstalled: "未安装"
            }
        }
    }

    fileprivate struct Problem: Codable, Equatable {
        let stage: Stage
        let recovery: Recovery
    }

    private struct Installation: Codable, Equatable {
        let current: Receipt
        // 停用时只检查签名，保留上一次可用的副本，首次成功启动后释放。
        let fallback: Receipt?
        let lastGood: String?
        var problem: Problem?

        init(current: Receipt, fallback: Receipt? = nil, lastGood: String?, problem: Problem? = nil) {
            self.current = current
            self.fallback = fallback
            self.lastGood = lastGood
            self.problem = problem
        }

        init(from decoder: Decoder) throws {
            let data = try decoder.container(keyedBy: CodingKeys.self)
            current = try data.decode(Receipt.self, forKey: .current)
            fallback = try data.decodeIfPresent(Receipt.self, forKey: .fallback)
            // A missing or damaged optional diagnostic leaves the installation intact.
            let version = try? data.decode(String.self, forKey: .lastGood)
            lastGood = version == current.info.version || version == fallback?.info.version ? version : nil
            problem = try? data.decode(Problem.self, forKey: .problem)
        }
    }

    /// 每次预览独立持有决定。新文件和新版本都会从未信任状态开始。
    @MainActor
    final class Review: ObservableObject, Identifiable {
        let id = UUID()
        let receipt: Receipt
        let prior: Receipt?
        let lastGood: String
        @Published fileprivate var problem: Problem?

        var issue: String? {
            guard let problem else { return nil }
            let suffix = problem.stage == .interrupted ? "" : "失败"
            return "\(problem.stage.title)\(suffix)，\(problem.recovery.title)"
        }

        var showsDiagnostic: Bool { installed || problem != nil }

        var diagnosticText: String? {
            guard showsDiagnostic else { return nil }
            let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
            let host = version?.range(of: #"^[0-9]{1,5}\.[0-9]{1,5}\.[0-9]{1,5}\z"#, options: .regularExpression) == nil
                ? nil : version
            return [
                "平台  macOS arm64", "NotchBase  \(host ?? "暂无记录")",
                "模块标识  \(receipt.info.id)", "模块版本  \(receipt.info.version)",
                "最近一次正常加载  \(lastGood)", "失败阶段  \(problem?.stage.title ?? "暂无记录")",
                "恢复结果  \(problem?.recovery.title ?? "暂无记录")"
            ].joined(separator: "\n")
        }

        fileprivate let package: PluginPackage?
        fileprivate let originalProblem: Problem?
        @Published var trusted = false
        @Published var placement = 0

        fileprivate init(receipt: Receipt, prior: Receipt?, package: PluginPackage?,
                         lastGood: String? = nil, problem: Problem? = nil, originalProblem: Problem? = nil) {
            self.originalProblem = originalProblem
            self.lastGood = lastGood ?? "暂无记录"
            self.problem = problem
            self.receipt = receipt
            self.prior = prior
            self.package = package
        }

        var installed: Bool { package == nil }
        var repair: Bool { !installed && prior?.fileHash == receipt.fileHash }
        var restoresOriginal: Bool { originalProblem != nil }
    }

    private static let key = "modules.nativePlugins.v1"
    private let registry: ModuleRegistry
    private let defaults: UserDefaults
    private let directory: URL
    private let backend: Backend
    let safeMode: Bool
    private var records: [String: Installation] = [:]

    init(registry: ModuleRegistry, defaults: UserDefaults, directory: URL?, safeMode: Bool, backend: Backend) {
        self.registry = registry
        self.defaults = defaults
        self.safeMode = safeMode
        self.backend = backend
        self.directory = directory ?? URL.applicationSupportDirectory.appending(path: "NotchBase/Plugins", directoryHint: .isDirectory)
        let stored = defaults.dictionary(forKey: Self.key) ?? [:]
        for id in stored.keys.sorted().prefix(12) {
            guard let data = stored[id] as? Data,
                  let record = try? JSONDecoder().decode(Installation.self, from: data),
                  record.current.valid, record.current.info.id == id else { continue }
            if let old = record.fallback, !old.valid || old.info.id != id || old.info.author != record.current.info.author { continue }
            records[id] = record
        }
    }

    var installedIDs: Set<String> { Set(records.keys) }

    func installed(_ id: String) -> Receipt? { records[id]?.current }

    func details(_ id: String) -> Review? {
        guard let record = records[id] else { return nil }
        return Review(receipt: record.current, prior: record.current, package: nil,
                      lastGood: record.lastGood, problem: record.problem)
    }

    // 停用更新失败且备用副本不可用时，允许用户重新确认当时保留的那一份原件。
    private func restorableProblem(for receipt: Receipt) -> Problem? {
        let id = receipt.info.id
        guard let record = records[id], record.problem?.recovery == .reimport,
              !registry.shouldLoadPlugin(id), let previous = record.fallback,
              previous.fileHash == receipt.fileHash, previous.info == receipt.info,
              previous.info.parts.lexicographicallyPrecedes(record.current.info.parts) else { return nil }
        return record.problem
    }

    func inspect(_ package: PluginPackage, filename: String) throws -> Review {
        guard !safeMode else { throw PluginIssue("安全模式下，原生模块已暂停。请正常启动 NotchBase 后再安装。") }
        let info = package.info
        let prior = installed(info.id)
        let receipt = Receipt(info: info, filename: filename, fileHash: package.fileHash)
        guard receipt.valid else { throw PluginIssue("请检查模块信息和文件名。") }
        if let prior {
            guard let existing = registry.modules.first(where: { $0.id == info.id }), registry.isPlugin(existing) else {
                throw PluginIssue("已安装模块的标识发生冲突，请先核对模块来源。")
            }
            guard prior.info.author == info.author else { throw PluginIssue("此模块的署名与已安装的版本不同，请核对来源。") }
            if prior.fileHash == package.fileHash {
                if (existing as? DeferredPlugin)?.problem == nil, (try? snapshot(prior)) != nil,
                   let review = details(info.id) {
                    return review
                }
            } else if !prior.info.parts.lexicographicallyPrecedes(info.parts) {
                guard let problem = restorableProblem(for: receipt) else {
                    throw PluginIssue("已安装 \(prior.info.version) 版，请向作者获取更高版本。")
                }
                return Review(receipt: receipt, prior: prior, package: package, originalProblem: problem)
            }
        } else {
            if let title = registry.installedBundleTitle(forPackage: info.id) {
                throw PluginIssue("「\(title)」已随应用安装。要改用独立包，请先在「模块与页面」移除随附版。")
            }
            guard registry.availableForPlugin(info.id) else { throw PluginIssue("已有模块使用此标识，请联系作者。") }
            guard records.count < 12 else { throw PluginIssue("最多安装 12 个原生模块，请先移除暂时不用的模块。") }
        }
        return Review(receipt: receipt, prior: prior, package: package)
    }

    func restore() {
        for id in records.keys.sorted() {
            guard let record = records[id], registry.availableForPlugin(id) else { continue }
            let receipt = record.current
            guard !safeMode, registry.shouldLoadPlugin(id) else {
                registry.registerPlugin(DeferredPlugin(receipt))
                continue
            }
            var stage = Stage.interrupted
            do {
                guard !FileManager.default.fileExists(atPath: marker(receipt).path) else {
                    throw PluginIssue("上次加载中断。请核对来源，再手动启用或移除此模块。")
                }
                try activate(receipt, replacing: nil, stage: &stage)
                let issue = record.problem
                let keep = record.lastGood == receipt.info.version && (issue?.recovery == .kept || issue?.recovery == .restored)
                loaded(receipt, problem: keep ? issue : nil)
            } catch {
                failed(id, stage, stage.recovery)
                registry.registerPlugin(DeferredPlugin(receipt, problem: "加载已暂停。请检查模块，或重新导入安装文件。"))
            }
        }
    }

    func install(_ request: Review) throws {
        guard !safeMode, request.trusted, request.problem == nil, let package = request.package else { throw PluginIssue("请重新选择模块。") }
        let receipt = request.receipt
        let id = receipt.info.id
        let existing = registry.modules.first { $0.id == id }
        guard receipt.fileHash == package.fileHash, receipt.info == package.info, request.prior == installed(id),
              !request.restoresOriginal || request.originalProblem == restorableProblem(for: receipt),
              existing.map({ registry.isPlugin($0) }) ?? (registry.availableForPlugin(id) && request.prior == nil) else {
            throw PluginIssue("模块列表已变化，请重新确认安装。")
        }
        // 确认前仍可能收到投放。停用保留实例，更新和重新安装都会替换它。
        if let work = existing as? any ModuleWithTemporaryWork {
            if let warning = work.replacementWarning {
                let prompt = registry.isEnabled(work) ? "" : "请先启用「\(work.title)」。\n"
                throw PluginIssue(prompt + warning)
            }
            if registry.isEnabled(work), let warning = work.editorCloseWarning ?? work.disableWarning {
                throw PluginIssue("\(warning)\n请先完成当前工作，或确认停用「\(work.title)」后再更新。")
            }
        }
        var stage = Stage.save
        let path = archive(receipt)
        let enabled = existing == nil || registry.shouldLoadPlugin(id)
        let fallback = enabled ? nil : (records[id]?.fallback ?? records[id]?.current)
        do {
            try ensureFolder()
            if !enabled {
                stage = .verify
                try withBinary(package) { try backend.verify($0) }
            }
            stage = .save
            try package.data.write(to: path, options: .atomic)
            if enabled {
                try activate(receipt, replacing: existing, package: package, stage: &stage)
            } else if let existing {
                guard registry.detach(existing, replacingWith: DeferredPlugin(receipt)) else { throw changed }
            }
        } catch {
            removeIfUnused(receipt)
            // 写入失败时保留恢复入口，允许用户稍后重试。
            if request.restoresOriginal { throw error }
            if let previous = installed(id) {
                let intact = (try? snapshot(previous)) != nil
                failed(id, stage, intact ? .kept : .reimport)
            } else {
                // 首次失败只留在当前确认窗口，关闭时连同待安装的包一起释放。
                request.trusted = false
                request.problem = Problem(stage: stage, recovery: .notInstalled)
            }
            throw error
        }
        if enabled {
            loaded(receipt)
        } else {
            let restored = request.originalProblem.map { Problem(stage: $0.stage, recovery: .restored) }
            save(Installation(current: receipt, fallback: fallback?.fileHash == receipt.fileHash ? nil : fallback,
                              lastGood: records[id]?.lastGood, problem: restored), id: id)
        }
        registry.saveOrder()
    }

    func enable(_ module: any NotchModule) throws {
        guard !safeMode else { throw PluginIssue("请正常启动 NotchBase 后再启用原生模块。") }
        guard registry.isPlugin(module), let record = records[module.id] else { throw changed }
        if !(module is DeferredPlugin) {
            registry.setEnabled(true, for: module)
            return
        }
        var stage = Stage.read
        do {
            try activate(record.current, replacing: module, stage: &stage)
            loaded(record.current)
        } catch {
            guard let previous = record.fallback else {
                failed(module.id, stage, stage.recovery)
                throw error
            }
            let problem = Problem(stage: stage, recovery: .restored)
            do {
                try activate(previous, replacing: module, stage: &stage)
                loaded(previous, problem: problem)
            } catch {
                failed(module.id, stage, stage.recovery)
                if stage.recovery == .reimport {
                    throw PluginIssue("原版副本也无法读取。请重新导入原版安装文件。")
                }
                throw error
            }
            throw PluginIssue("新版加载失败，已恢复到 \(previous.info.version) 版。")
        }
    }

    func remove(_ module: any NotchModule, from layout: PageLayout) throws {
        guard registry.isPlugin(module), records[module.id] != nil else { throw changed }
        // 安全模式和未加载的停用模块只有安装记录。移除时不会为了清理而加载代码。
        if let shelf = module as? any ShelfRestoring, !shelf.discardRestoredContent() {
            throw PluginIssue("无法清理「\(module.title)」的本机副本。已保留安装，请检查文件后重试。")
        }
        guard registry.detach(module) else { throw changed }
        if !registry.hasBundle(module.id) { layout.forget(module.id) }
        save(nil, id: module.id)
    }

    private var changed: PluginIssue { PluginIssue("模块已变化，请重新打开设置。") }

    private func loaded(_ receipt: Receipt, problem: Problem? = nil) {
        save(Installation(current: receipt, lastGood: receipt.info.version, problem: problem), id: receipt.info.id)
    }

    private func failed(_ id: String, _ stage: Stage, _ recovery: Recovery) {
        guard var record = records[id] else { return }
        record.problem = Problem(stage: stage, recovery: recovery)
        save(record, id: id)
    }

    private func activate(_ receipt: Receipt, replacing old: (any NotchModule)?,
                          package: PluginPackage? = nil, stage: inout Stage) throws {
        stage = .read
        let current: PluginPackage
        do {
            current = try package ?? snapshot(receipt)
        } catch {
            if error is PluginIssue { stage = .verify }
            throw error
        }
        stage = .save
        let sentinel = marker(receipt)
        // 只在加载与首次激活期间保留标记。如果原生代码使宿主退出，下次启动会跳过它。
        try Data().write(to: sentinel, options: .atomic)
        defer { try? FileManager.default.removeItem(at: sentinel) }
        stage = .load
        let instance: any NotchModule
        do {
            instance = try withBinary(current) { try backend.load($0) }
        } catch {
            if NativePluginLoader.failedVerification(error) { stage = .verify }
            throw error
        }
        stage = .verify
        guard instance.id == receipt.info.id, instance.title == receipt.info.title else {
            throw PluginIssue("模块实际名称或标识与预览不同，请向作者核实。")
        }
        try receipt.info.verifyFeatures(of: instance)
        stage = .save
        if let old {
            guard registry.detach(old, replacingWith: instance) else { throw changed }
        } else {
            guard registry.registerPlugin(instance) else { throw changed }
        }
        registry.setEnabled(true, for: instance)
    }

    private func ensureFolder() throws {
        let fm = FileManager.default
        // 单独检查应用目录和模块目录，避免经过重定向的上级目录写入或清理副本。
        for folder in [directory.deletingLastPathComponent(), directory] {
            if !fm.fileExists(atPath: folder.path) {
                try fm.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            }
            guard try fm.attributesOfItem(atPath: folder.path)[.type] as? FileAttributeType == .typeDirectory else {
                throw PluginIssue("请检查原生模块目录的访问权限。")
            }
        }
    }

    private func archive(_ item: Receipt) -> URL { directory.appending(path: item.fileHash + ".notchplugin") }
    private func marker(_ item: Receipt) -> URL { directory.appending(path: item.fileHash + ".loading") }

    private func snapshot(_ item: Receipt) throws -> PluginPackage {
        try ensureFolder()
        let package = try PluginPackage.read(archive(item))
        guard package.info == item.info, package.fileHash == item.fileHash else {
            throw PluginIssue("本机副本已变化，请重新导入可信的原文件。")
        }
        return package
    }

    /// 仅从已确认的内存快照提取单个映像。每次使用独占目录，避免读取可被替换的原路径。
    private func withBinary<T>(_ package: PluginPackage, use: (URL) throws -> T) throws -> T {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: package.info.sha256 + ".dylib")
        try package.binary.write(to: file, options: .withoutOverwriting)
        return try use(file)
    }

    private func save(_ next: Installation?, id: String) {
        let old = records[id]
        guard old != next else { return }
        records[id] = next
        defaults.set(records.compactMapValues { try? JSONEncoder().encode($0) }, forKey: Self.key)
        if let old {
            removeIfUnused(old.current)
            if let previous = old.fallback { removeIfUnused(previous) }
        }
    }

    private func removeIfUnused(_ item: Receipt) {
        guard !records.values.contains(where: {
            $0.current.fileHash == item.fileHash || $0.fallback?.fileHash == item.fileHash
        }), (try? ensureFolder()) != nil else { return }
        for url in [archive(item), marker(item)] {
            if let type = try? FileManager.default.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType,
               type == .typeRegular || type == .typeSymbolicLink {
                try? FileManager.default.removeItem(at: url)
            }
        }
    }
}

@MainActor
private final class DeferredPlugin: DeferredModule {
    let id: String
    let title: String
    let icon = "puzzlepiece.extension"
    let summary: String
    let problem: String?
    let declaresCompactNotices: Bool
    init(_ receipt: PluginStore.Receipt, problem: String? = nil) {
        id = receipt.info.id
        title = receipt.info.title
        self.problem = problem
        declaresCompactNotices = receipt.info.capabilities?.contains(.compactNotices) == true
        summary = problem ?? receipt.info.summary
    }
    func makeExpandedView() -> AnyView { AnyView(EmptyView()) }
}
