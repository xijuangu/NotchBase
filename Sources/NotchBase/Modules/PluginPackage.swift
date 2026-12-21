import CryptoKit
import Foundation

struct PluginIssue: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

/// 一个安装文件只含一个平台的代码。预览与确认共享同一份只读快照。
struct PluginPackage: Sendable {
    struct Info: Codable, Equatable, Sendable {
        let format: Int
        let platform: String
        let id: String
        let title: String
        let author: String
        let version: String
        let summary: String
        let sha256: String

        var parts: [UInt16] {
            version.split(separator: ".", omittingEmptySubsequences: false).compactMap { UInt16($0) }
        }

        func validate() throws {
            guard format == 1 else { throw PluginIssue("请向作者获取兼容当前 NotchBase 的模块。") }
            guard platform == "macos-arm64" else {
                throw PluginIssue(platform == "windows-x64"
                    ? "这是 Windows 模块。请向作者获取 Apple 芯片 Mac 版。"
                    : "请选择适用于 Apple 芯片 Mac 的模块。")
            }
            guard SharedCard.validID(id), !id.hasPrefix("shared."),
                  SharedCard.displayText(title, limit: 40), SharedCard.displayText(author, limit: 60),
                  summary.isEmpty || SharedCard.displayText(summary, limit: 160),
                  version.utf8.count <= 17, parts.count == 3, parts.map(String.init).joined(separator: ".") == version,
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
        let decoder = JSONDecoder()
        guard data.count <= maximumBytes, let source = String(data: data, encoding: .utf8),
              let contents = try? decoder.decode(Contents.self, from: data),
              SharedCard.fieldCount(source) == 9 else {
            throw PluginIssue("无法读取 .notchplugin，请重新下载模块或联系作者。")
        }
        let info = contents.info
        try info.validate()
        let encoded = contents.payload
        guard let binary = Data(base64Encoded: encoded), !binary.isEmpty, binary.count <= 8 * 1024 * 1024,
              binary.base64EncodedString() == encoded, digest(binary) == info.sha256 else {
            throw PluginIssue("模块内容校验失败。请重新下载完整文件。")
        }
        return Self(info: info, fileHash: digest(data), data: data, binary: binary)
    }
}
