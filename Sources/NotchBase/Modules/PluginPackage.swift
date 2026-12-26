import CryptoKit
import Foundation
#if canImport(NotchBaseSDK)
import NotchBaseSDK
#endif

struct PluginIssue: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

/// 一个安装文件只含一个平台的代码。预览与确认共享同一份只读快照。
struct PluginPackage: Sendable {
    static let currentHostVersion = "2.10.0"
    private static let invalidMinimum = PluginIssue("请向作者核对 minimumHostVersion，应为 2.5.0 或更高的三段版本号，每段省略前导零。")
    private static let invalidCapabilities = PluginIssue("请向作者核对 capabilities 数组，可填写 actions、fileDrop、textDrop、compactNotices 和 moduleLayout，每项最多填写一次。")

    struct Info: Codable, Equatable, Sendable {
        let format: Int
        let platform: String
        let id: String
        let title: String
        let author: String
        let version: String
        let summary: String
        let sha256: String
        let minimumHostVersion: String?
        let capabilities: [ModuleCapability]?

        var featureNames: [String] {
            ModuleCapability.allCases.filter { capabilities?.contains($0) == true }.map {
                switch $0 {
                case .actions: "快捷操作"
                case .fileDrop: "接收文件"
                case .textDrop: "接收文字"
                case .compactNotices: "紧凑通知"
                case .moduleLayout: "自适应布局"
                }
            }
        }

        @MainActor
        func verifyFeatures(of module: any NotchModule) throws {
            let features = Set(ModuleCapability.provided(by: module))
            if let capabilities {
                guard Set(capabilities) == features else {
                    throw PluginIssue("模块提供的功能与安装预览不同，请向作者核实。")
                }
            } else if !features.isDisjoint(with: [.compactNotices, .moduleLayout]) {
                throw PluginIssue("模块提供的功能与安装预览不同，请向作者核实。")
            }
        }

        private static func numbers(_ value: String) -> [UInt16]? {
            guard (5...17).contains(value.utf8.count) else { return nil }
            let parts = value.split(separator: ".", omittingEmptySubsequences: false).compactMap { UInt16($0) }
            guard parts.count == 3, parts.map(String.init).joined(separator: ".") == value else { return nil }
            return parts
        }

        var parts: [UInt16] { Self.numbers(version) ?? [] }

        func validate() throws {
            switch format {
            case 1 where minimumHostVersion == nil && capabilities == nil: break
            case 2:
                guard let minimumHostVersion, let minimum = Self.numbers(minimumHostVersion),
                      !minimum.lexicographicallyPrecedes([2, 5, 0]) else { throw invalidMinimum }
                guard let capabilities, capabilities.count <= ModuleCapability.allCases.count,
                      Set(capabilities).count == capabilities.count else { throw invalidCapabilities }
                if minimum.lexicographicallyPrecedes([2, 6, 0]),
                   capabilities.contains(.compactNotices) || capabilities.contains(.moduleLayout) {
                    throw PluginIssue("紧凑通知和自适应布局需要 minimumHostVersion 为 2.6.0 或更高版本。")
                }
                let current = PluginPackage.currentHostVersion
                guard let installed = Self.numbers(current), !installed.lexicographicallyPrecedes(minimum) else {
                    throw PluginIssue("此模块需要 NotchBase \(minimumHostVersion) 或更高版本。当前为 \(current)，请先更新应用。")
                }
            default:
                throw PluginIssue("请向作者获取兼容当前 NotchBase 版本的模块。")
            }
            guard platform == "macos-arm64" else {
                throw PluginIssue(platform == "windows-x64"
                    ? "此模块适用于 Windows。请向作者获取 Apple 芯片 Mac 版。"
                    : "请选择适用于 Apple 芯片 Mac 的模块。")
            }
            guard SharedCard.validID(id), !id.hasPrefix("shared."),
                  SharedCard.displayText(title, limit: 40), SharedCard.displayText(author, limit: 60),
                  summary.isEmpty || SharedCard.displayText(summary, limit: 160),
                  Self.numbers(version) != nil,
                  PluginPackage.validDigest(sha256) else {
                throw PluginIssue("模块信息不完整或格式有误，请向作者获取有效的安装文件。")
            }
        }
    }

    private struct Contents: Decodable {
        private enum Key: CodingKey { case payload }
        let info: Info
        let payload: String

        init(from decoder: Decoder) throws {
            info = try Info(from: decoder)
            payload = try decoder.container(keyedBy: Key.self).decode(String.self, forKey: .payload)
        }
    }
    private static let maximumBytes = 12 * 1024 * 1024
    let info: Info
    let fileHash: String
    let data: Data
    let binary: Data

    static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func validDigest(_ value: String) -> Bool {
        value.utf8.count == 64 && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    static func read(_ url: URL) throws -> Self {
        guard SharedCard.displayText(url.lastPathComponent, limit: 255) else {
            throw PluginIssue("请先移除文件名里的隐藏字符或首尾空格，再导入模块。")
        }
        return try parse(SharedCard.readFile(url, extension: "notchplugin", limit: maximumBytes))
    }

    static func parse(_ data: Data) throws -> Self {
        let invalid = PluginIssue("无法读取模块包，请重新下载或联系作者。")
        guard data.count <= maximumBytes, let source = String(data: data, encoding: .utf8) else { throw invalid }
        let contents: Contents
        do {
            contents = try JSONDecoder().decode(Contents.self, from: data)
        } catch DecodingError.typeMismatch(_, let context), DecodingError.valueNotFound(_, let context),
                DecodingError.dataCorrupted(let context) {
            switch context.codingPath.first?.stringValue {
            case "minimumHostVersion": throw invalidMinimum
            case "capabilities": throw invalidCapabilities
            default: throw invalid
            }
        } catch { throw invalid }
        let info = contents.info
        guard SharedCard.fieldCount(source) == (info.format == 2 ? 11 : 9) else {
            if info.format == 2 && info.minimumHostVersion == nil { throw invalidMinimum }
            if info.format == 2 && info.capabilities == nil { throw invalidCapabilities }
            throw invalid
        }
        try info.validate()
        let encoded = contents.payload
        guard let binary = Data(base64Encoded: encoded), !binary.isEmpty, binary.count <= 8 * 1024 * 1024,
              binary.base64EncodedString() == encoded, digest(binary) == info.sha256 else {
            throw PluginIssue("模块内容校验失败。请重新下载完整文件。")
        }
        return Self(info: info, fileHash: digest(data), data: data, binary: binary)
    }
}
