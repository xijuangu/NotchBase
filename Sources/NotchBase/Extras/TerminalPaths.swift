import Darwin
import Foundation

/// 行列号从 1 开始，路径本身不包含诊断后缀。
struct TerminalLocation: Equatable, Sendable {
    let url: URL
    let line: Int?
    let column: Int?
}

/// 仅在用户明确请求时调用。终端输出是普通文本，不进行 shell 展开、目录搜索或打开操作。
enum TerminalPaths {
    static let maxLineBytes = 16_384
    static let maxPathBytes = 4_096
    static let maxCandidates = 4

    private static let quotes: [Character: Character] = [
        "\"": "\"", "'": "'", "\u{60}": "\u{60}", "“": "”", "‘": "’", "「": "」", "『": "』"
    ]
    private static let brackets: [Character: Character] = [
        "(": ")", "[": "]", "{": "}", "<": ">", "（": "）", "【": "】", "《": "》"
    ]

    /// offset 是从 0 开始的 Character 偏移，不是终端列号或 UTF-16 位置。
    static func resolve(line: String, at offset: Int, directory: String) -> URL? {
        locate(line: line, at: offset, directory: directory)?.url
    }

    static func locate(line: String, at offset: Int, directory: String) -> TerminalLocation? {
        guard offset >= 0, line.utf8.count <= maxLineBytes, safe(line, tabs: true) else { return nil }
        let characters = Array(line)
        guard characters.indices.contains(offset) else { return nil }
        var start = 0
        var closing: Character?
        var escaped = false
        var literalUntil = 0
        for (i, character) in characters.enumerated() {
            if i < literalUntil { continue }
            if escaped { escaped = false; continue }
            if character == "\\" && closing != "'" { escaped = true; continue }
            if let quote = closing {
                // zsh 用 '\'' 表达引用中的单引号。保持这一整段为同一个词。
                if character == quote {
                    if quote == "'", characters[i...].starts(with: "'\\''") { literalUntil = i + 4 }
                    else { closing = nil }
                }
            } else if let quote = quotes[character],
                      i == start || brackets[characters[i - 1]] != nil {
                closing = quote
            } else if character.isWhitespace {
                if i == offset { return nil }
                if i > offset {
                    return locate(selection: String(characters[start..<i]), directory: directory)
                }
                start = i + 1
            }
        }
        guard closing == nil, !escaped else { return nil }
        return locate(selection: String(characters[start...]), directory: directory)
    }

    /// 选区只解释为一条路径。未加引号的空格也属于路径，绝不挑一段存在的子串代替原选区。
    static func resolve(selection: String, directory: String, home: String? = nil) -> URL? {
        locate(selection: selection, directory: directory, home: home)?.url
    }

    static func locate(selection: String, directory: String, home: String? = nil) -> TerminalLocation? {
        guard selection.utf8.count <= maxPathBytes, safe(selection) else { return nil }
        let selected = selection.trimmingCharacters(in: .whitespaces)
        guard !selected.isEmpty else { return nil }
        var seen = Set<String>()
        for candidate in candidates(selected) {
            guard let path = localPath(candidate.token, directory: directory, home: home),
                  !path.isEmpty, path.utf8.count <= maxPathBytes, safe(path), seen.insert(path).inserted else { continue }
            // 先按原路径查找，不能把不存在的中间目录与 .. 抵消后再试。
            var info = stat()
            guard stat(path, &info) == 0 else {
                if errno == ENOENT || errno == ENOTDIR { continue }
                return nil
            }
            // 两次查询都跟随符号链接，不打开文件。已存在的特殊文件或非本地卷不能降级为其他候选。
            var volume = statfs()
            guard statfs(path, &volume) == 0, accepts(mode: info.st_mode, volumeFlags: volume.f_flags) else {
                return nil
            }
            let folder = info.st_mode & S_IFMT == S_IFDIR
            let url = URL(fileURLWithPath: path, isDirectory: folder)
            let absolute = path.contains("/../") || path.hasSuffix("/..")
                ? url.resolvingSymlinksInPath() : url.standardizedFileURL
            return TerminalLocation(url: absolute, line: folder ? nil : candidate.line,
                                    column: folder ? nil : candidate.column)
        }
        return nil
    }

    static func accepts(mode: mode_t, volumeFlags: UInt32) -> Bool {
        let type = mode & S_IFMT
        return volumeFlags & UInt32(MNT_LOCAL) != 0 && (type == S_IFREG || type == S_IFDIR)
    }

    static func safe(_ value: String, tabs: Bool = false) -> Bool {
        value.unicodeScalars.allSatisfy { scalar in
            if scalar == "\t" && tabs { return true }
            switch scalar.properties.generalCategory {
            case .control, .lineSeparator, .paragraphSeparator: return false
            case .format: return scalar.value == 0x200D || scalar.value == 0x200C
            default: return true
            }
        }
    }

    struct Candidate {
        let token: String
        let line: Int?
        let column: Int?
    }

    /// 先匹配真实文件名，再逐层剥离诊断位置、外层标点与引号。不截短目录或尝试邻近单词。
    static func candidates(_ original: String) -> [Candidate] {
        var values = [Candidate(token: original, line: nil, column: nil)]
        var token = original
        var line: Int?
        var column: Int?
        var strippedLocation = false
        for _ in 1..<maxCandidates {
            let wrapped = token.count > 1 && token.first.flatMap { quotes[$0] } == token.last
            let body = token.dropLast(wrapped ? 1 : 0)
            if let last = token.last, "，。；：、,;:!！".contains(last) ||
                (last == "." && !token.hasSuffix("..") && token.count > 1) {
                token.removeLast()
                guard !token.hasSuffix("/") else { break }
            } else if token.count > 1, let first = token.first, brackets[first] == token.last {
                token = String(token.dropFirst().dropLast())
            } else if let location = body.range(
                of: #"(:[0-9]{1,10}(:[0-9]{1,10})?|\([0-9]{1,10}(,[0-9]{1,10})?\))$"#,
                options: .regularExpression
            ) {
                guard !strippedLocation, !body[..<location.lowerBound].hasSuffix("/") else { break }
                strippedLocation = true
                let coordinates = body[location].split { !$0.isNumber }
                if let first = coordinates.first, let row = Int32(first), row > 0 {
                    line = Int(row)
                    if coordinates.count == 2, let col = Int32(coordinates[1]), col > 0 {
                        column = Int(col)
                    }
                }
                token.removeSubrange(location)
            } else if let last = token.last, let pair = brackets.first(where: { $0.value == last }),
                      !token.contains(pair.key) {
                token.removeLast()
            } else {
                break
            }
            guard !token.isEmpty else { break }
            values.append(Candidate(token: token, line: line, column: column))
        }
        return values
    }

    private static func localPath(_ token: String, directory: String, home: String?) -> String? {
        var text = token
        let quote = text.first.flatMap { quotes[$0] }
        if let quote {
            guard text.count > 1, text.last == quote else { return nil }
            text = String(text.dropFirst().dropLast())
            if quote == "'" { text = text.replacingOccurrences(of: "'\\''", with: "'") }
        }
        guard !text.isEmpty else { return nil }
        if text.lowercased().hasPrefix("file:") { return filePath(text) }
        // 本地文件名本身可能以 :行:列 结尾。优先查找原名，同时拒绝 URL、远端主机和网络共享写法。
        guard !text.hasPrefix("\\\\"), !text.contains("://"),
              text.range(of: #"^[A-Za-z][A-Za-z0-9.+-]*:(?![0-9]{1,10}(:[0-9]{1,10})?$)"#, options: .regularExpression) == nil,
              !text.contains(":/") else { return nil }
        if quote != "'" && text.contains("\\") {
            var escaped = false
            var decoded = ""
            for character in text {
                if !escaped && character == "\\" { escaped = true; continue }
                if escaped && (character.isLetter || character.isNumber || character == "/") { return nil }
                decoded.append(character)
                escaped = false
            }
            guard !escaped else { return nil }
            text = decoded
        }
        if text.hasPrefix("/") { return text.hasPrefix("//") ? nil : text }
        let tilde = text == "~" || text.hasPrefix("~/")
        guard tilde || !text.hasPrefix("~") else { return nil }
        let root = tilde ? (home ?? FileManager.default.homeDirectoryForCurrentUser.path) : directory
        guard root.utf8.count <= maxPathBytes, root.hasPrefix("/"), !root.hasPrefix("//") else { return nil }
        return root + (root.hasSuffix("/") ? "" : "/") + (tilde ? String(text.dropFirst(2)) : text)
    }

    /// 只接受绝对路径的 file:/、file:/// 和 file://localhost/，先验证主机再做一次百分号解码。
    private static func filePath(_ text: String) -> String? {
        var tail = text.dropFirst(5)
        if tail.hasPrefix("//") {
            tail = tail.dropFirst(2)
            guard let slash = tail.firstIndex(of: "/") else { return nil }
            let host = tail[..<slash]
            guard host.isEmpty || host.lowercased() == "localhost" else { return nil }
            tail = tail[slash...]
        }
        guard tail.hasPrefix("/"), !tail.contains("?"), !tail.contains("#"), !tail.contains("\\"),
              let path = tail.removingPercentEncoding, !path.hasPrefix("//") else { return nil }
        return path
    }
}
