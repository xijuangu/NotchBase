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

    private struct Installation: Codable, Equatable {
        let current: Receipt
        // 停用时只检查签名，保留上一次可用的副本，首次成功启动后释放。
        let fallback: Receipt?
    }

    /// 每次预览独立持有决定。新文件和新版本都会从未信任状态开始。
    @MainActor
    final class Review: ObservableObject, Identifiable {
        let id = UUID()
        let receipt: Receipt
        let prior: Receipt?
        fileprivate let package: PluginPackage?
        @Published var trusted = false
        @Published var placement = 0

        fileprivate init(receipt: Receipt, prior: Receipt?, package: PluginPackage?) {
            self.receipt = receipt
            self.prior = prior
            self.package = package
        }

        var installed: Bool { package == nil }
        var repair: Bool { !installed && prior?.fileHash == receipt.fileHash }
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

    func installed(_ id: String) -> Receipt? { records[id]?.current }

    func details(_ id: String) -> Review? {
        guard let receipt = installed(id) else { return nil }
        return Review(receipt: receipt, prior: receipt, package: nil)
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
                if (existing as? DeferredPlugin)?.problem == nil, (try? snapshot(prior)) != nil {
                    return Review(receipt: prior, prior: prior, package: nil)
                }
            } else if !prior.info.parts.lexicographicallyPrecedes(info.parts) {
                throw PluginIssue("已安装 \(prior.info.version) 版，请向作者获取更高版本。")
            }
        } else {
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
            do {
                guard !FileManager.default.fileExists(atPath: marker(receipt).path) else {
                    throw PluginIssue("上次加载中断。请核对来源，再手动启用或移除此模块。")
                }
                try activate(receipt, replacing: nil)
                if record.fallback != nil { save(Installation(current: receipt, fallback: nil), id: id) }
            } catch {
                registry.registerPlugin(DeferredPlugin(receipt, problem: "加载已暂停。请检查模块，或重新导入安装文件。"))
            }
        }
    }

    func install(_ request: Review) throws {
        guard !safeMode, request.trusted, let package = request.package else { throw PluginIssue("请重新选择模块。") }
        let receipt = request.receipt
        let id = receipt.info.id
        let existing = registry.modules.first { $0.id == id }
        guard receipt.fileHash == package.fileHash, receipt.info == package.info, request.prior == installed(id),
              existing.map({ registry.isPlugin($0) }) ?? (registry.availableForPlugin(id) && request.prior == nil) else {
            throw PluginIssue("模块列表已变化，请重新确认安装。")
        }
        try ensureFolder()
        let path = archive(receipt)
        let enabled = existing == nil || registry.shouldLoadPlugin(id)
        let fallback = enabled ? nil : (records[id]?.fallback ?? records[id]?.current)
        do {
            if !enabled { try withBinary(package) { try backend.verify($0) } }
            try package.data.write(to: path, options: .atomic)
            if enabled {
                try activate(receipt, replacing: existing, package: package)
            } else if let existing {
                guard registry.detach(existing, replacingWith: DeferredPlugin(receipt)) else { throw changed }
            }
        } catch {
            removeIfUnused(receipt)
            throw error
        }
        save(Installation(current: receipt, fallback: fallback == receipt ? nil : fallback), id: id)
        registry.saveOrder()
    }

    func enable(_ module: any NotchModule) throws {
        guard !safeMode else { throw PluginIssue("请正常启动 NotchBase 后再启用原生模块。") }
        guard registry.isPlugin(module), let record = records[module.id] else { throw changed }
        if !(module is DeferredPlugin) {
            registry.setEnabled(true, for: module)
            return
        }
        do {
            try activate(record.current, replacing: module)
            if record.fallback != nil { save(Installation(current: record.current, fallback: nil), id: module.id) }
        } catch {
            guard let previous = record.fallback else { throw error }
            try activate(previous, replacing: module)
            save(Installation(current: previous, fallback: nil), id: module.id)
            throw PluginIssue("新版加载失败，已恢复到 \(previous.info.version) 版。")
        }
    }

    func remove(_ module: any NotchModule, from layout: PageLayout) {
        guard registry.isPlugin(module), records[module.id] != nil, registry.detach(module) else { return }
        layout.forget(module.id)
        save(nil, id: module.id)
    }

    private var changed: PluginIssue { PluginIssue("模块已变化，请重新打开设置。") }

    private func activate(_ receipt: Receipt, replacing old: (any NotchModule)?, package: PluginPackage? = nil) throws {
        let current = try package ?? snapshot(receipt)
        let sentinel = marker(receipt)
        // 只在加载与首次激活期间保留标记。如果原生代码使宿主退出，下次启动会跳过它。
        try Data().write(to: sentinel, options: .atomic)
        defer { try? FileManager.default.removeItem(at: sentinel) }
        let instance = try withBinary(current) { try backend.load($0) }
        guard instance.id == receipt.info.id, instance.title == receipt.info.title else {
            throw PluginIssue("模块实际名称或标识与预览不同，请向作者核实。")
        }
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
    init(_ receipt: PluginStore.Receipt, problem: String? = nil) {
        id = receipt.info.id
        title = receipt.info.title
        self.problem = problem
        summary = problem ?? receipt.info.summary
    }
    func makeExpandedView() -> AnyView { AnyView(EmptyView()) }
}
