import Foundation
import Darwin

/// 共享文件描述时钟、文字和网页。读取、预览和恢复都只解析本地数据。
struct SharedCard: Codable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable { case clock, copy, link }

    struct Item: Codable, Equatable, Sendable {
        let kind: Kind
        let title: String
        let value: String
    }

    let format: Int
    let id: String
    let title: String
    let author: String
    let version: Int
    let items: [Item]
    var moduleID: String { "shared." + id }

    private static let maximumBytes = 16 * 1024

    func exportedData() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }

    private struct Invalid: LocalizedError {
        let message: String
        init(_ message: String) { self.message = message }
        var errorDescription: String? { message }
    }

    static func read(_ url: URL) throws -> SharedCard {
        try parse(readFile(url, extension: "notchmodule", limit: maximumBytes))
    }

    static func readFile(_ url: URL, extension suffix: String, limit: Int) throws -> Data {
        guard url.isFileURL, ["", "localhost"].contains(url.host?.lowercased() ?? ""),
              url.user == nil, url.password == nil, url.port == nil, url.query == nil, url.fragment == nil,
              url.pathExtension.lowercased() == suffix,
              url.path.hasPrefix("/"),
              !url.path.utf8.contains(0) else {
            throw Invalid("请选择本机的 .\(suffix) 文件。")
        }

        // 以非阻塞方式打开原件并拒绝符号链接。检查和读取使用同一描述符。
        let fd = url.withUnsafeFileSystemRepresentation { path in
            path.map { Darwin.open($0, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC | O_NOCTTY) } ?? -1
        }
        guard fd >= 0 else { throw Invalid("请检查读取权限，再选择原文件。") }
        defer { Darwin.close(fd) }
        var file = stat()
        var volume = statfs()
        guard fstat(fd, &file) == 0, file.st_mode & S_IFMT == S_IFREG,
              fstatfs(fd, &volume) == 0, volume.f_flags & UInt32(MNT_LOCAL) != 0 else {
            throw Invalid("请先把模块保存为本机的普通文件。")
        }
        guard file.st_size > 0, file.st_size <= limit else {
            throw Invalid("请选择完整的模块文件，大小上限为 " + (limit == maximumBytes ? "16 KiB" : "12 MiB") + "。")
        }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
        guard let data = try? handle.read(upToCount: limit + 1), data.count == file.st_size else {
            throw Invalid("文件读取不完整，请重新下载后再导入。")
        }
        return data
    }

    static func parse(_ data: Data) throws -> SharedCard {
        guard data.count <= maximumBytes else { throw Invalid("模块文件最大为 16 KiB。") }
        guard let source = String(data: data, encoding: .utf8),
              let card = try? JSONDecoder().decode(SharedCard.self, from: data) else {
            throw Invalid("请向分享者确认文件完整，格式为 .notchmodule。")
        }
        guard card.format == 1 else { throw Invalid("这张卡片使用了其他格式。请向分享者索取格式版本 1 的文件。") }
        // 所有字段都是必填项。解码成功后，多一个键就意味着多余字段或重名字段。
        guard fieldCount(source) == 6 + 3 * card.items.count else {
            throw Invalid("请移除额外或重复字段，检查整数格式和末尾逗号。")
        }
        guard validID(card.id) else {
            throw Invalid("模块标识应使用小写反向域名，例如 org.example.clock，最多 80 字节。")
        }
        guard card.version > 0 else { throw Invalid("模块版本必须是正整数。") }
        guard displayText(card.title, limit: 32), displayText(card.author, limit: 32) else {
            throw Invalid("模块名称和作者需各填 1 到 32 个字符，避免首尾空格及隐藏字符。")
        }
        guard (1...6).contains(card.items.count) else { throw Invalid("一张卡片可包含 1 到 6 行内容。") }

        for (i, item) in card.items.enumerated() {
            let row = "第 \(i + 1) 行"
            guard displayText(item.title, limit: 24) else {
                throw Invalid(row + "的标题需填 1 到 24 个字符，请去掉首尾空格和隐藏字符。")
            }
            switch item.kind {
            case .clock:
                let zone = item.value
                guard zone.utf8.count <= 64, ["UTC", "GMT"].contains(zone) || zone.contains("/"),
                      zone.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "_+-/".contains($0)) }),
                      TimeZone(identifier: zone) != nil else {
                    throw Invalid(row + "的时区请填写城市标识，例如 Asia/Shanghai。")
                }
            case .copy:
                guard item.value.utf8.count <= 512, isPlain(item.value, multiline: true),
                      !item.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    throw Invalid(row + "请填写要复制的纯文本，去掉隐藏字符，最多 512 字节。")
                }
            case .link:
                guard validatedURL(item.value) != nil else {
                    throw Invalid(row + "请填写带域名的 HTTPS 网址，例如 https://example.org。")
                }
            }
        }
        return card
    }

    /// 静态校验 HTTPS 地址。域名解析和跳转由浏览器处理。
    static func validatedURL(_ value: String) -> URL? {
        guard value.utf8.count <= 1024, value.hasPrefix("https://"),
              let parts = URLComponents(string: value, encodingInvalidCharacters: false),
              let host = parts.percentEncodedHost, host.utf8.count <= 253,
              parts.user == nil, parts.password == nil, parts.port == nil,
              value.dropFirst(8).prefix(while: { !"/?#".contains($0) }) == host,
              let decoded = value.removingPercentEncoding, isPlain(decoded), !decoded.contains("\\") else { return nil }
        let dns = host.lowercased().split(separator: ".", omittingEmptySubsequences: false)
        guard dns.count >= 2, dns.allSatisfy(validLabel),
              let suffix = dns.last, suffix.count >= 2, suffix.allSatisfy(\.isLetter),
              !["local", "localhost", "localdomain", "internal", "home", "lan", "corp", "arpa", "invalid", "test"].contains(suffix),
              !["localhost", "localhost6"].contains(dns.first) else { return nil }
        return parts.url
    }

    static func validID(_ id: String) -> Bool {
        guard id.utf8.count <= 80 else { return false }
        let labels = id.split(separator: ".", omittingEmptySubsequences: false)
        return labels.count >= 2 && labels.allSatisfy { $0.first?.isLetter == true && validLabel($0) }
    }

    private static func validLabel(_ name: Substring) -> Bool {
        !name.isEmpty && name.utf8.count <= 63 && name.last != "-" && name.first != "-" && !name.hasPrefix("xn--")
            && name.allSatisfy { $0.isASCII && ($0.isLowercase || $0.isNumber || $0 == "-") }
    }

    static func displayText(_ value: String, limit: Int) -> Bool {
        (1...limit).contains(value.unicodeScalars.count) && value == value.trimmingCharacters(in: .whitespacesAndNewlines)
            && isPlain(value)
    }

    private static func isPlain(_ value: String, multiline: Bool = false) -> Bool {
        value.unicodeScalars.allSatisfy { scalar in
            if multiline && (scalar == "\n" || scalar == "\t") { return true }
            switch scalar.properties.generalCategory {
            case .control, .format, .lineSeparator, .paragraphSeparator, .privateUse, .unassigned: return false
            default: return !scalar.properties.isDefaultIgnorableCodePoint
            }
        }
    }

    // JSONDecoder 会忽略未知或重复键，还接受 1.0 和尾逗号。只检查本格式额外限定的词法。
    static func fieldCount(_ source: String) -> Int? {
        var count = 0, quoted = false, escaped = false, comma = false
        for c in source.unicodeScalars {
            if quoted {
                if escaped { escaped = false }
                else if c == "\\" { escaped = true }
                else if c == "\"" { quoted = false }
                continue
            }
            switch c {
            case " ", "\n", "\r", "\t": continue
            case "\"": quoted = true
            case ":": count += 1
            case "]", "}": if comma { return nil }
            case "[", "{", ",", "0"..."9": break
            default: return nil
            }
            comma = c == ","
        }
        return count
    }
}
