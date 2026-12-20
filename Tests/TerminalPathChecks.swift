import Darwin
import Foundation

/// 只在项目的临时目录中建立测试树。不读取用户目录，不运行命令，不触发打开操作。
@main
enum TerminalPathChecks {
    static func main() throws {
        let fm = FileManager.default
        let root = URL(fileURLWithPath: fm.currentDirectoryPath, isDirectory: true)
            .appendingPathComponent("build/paths13/\(UUID().uuidString)", isDirectory: true)
        let directory = root.appendingPathComponent("项目 A", isDirectory: true)
        let source = directory.appendingPathComponent("Sources", isDirectory: true)
        let home = root.appendingPathComponent("模拟主目录", isDirectory: true)
        try fm.createDirectory(at: source, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        try fm.createDirectory(at: home, withIntermediateDirectories: false)
        let plain = source.appendingPathComponent("a.swift")
        let space = source.appendingPathComponent("示例 文件.swift")
        let awkward = source.appendingPathComponent("价格 #50% (原稿).md")
        let apostrophe = source.appendingPathComponent("it's here.swift")
        try Data().write(to: apostrophe)
        let hidden = home.appendingPathComponent(".zshrc")
        let readme = directory.appendingPathComponent("README")
        let punctuated = directory.appendingPathComponent("README!")
        let parent = root.appendingPathComponent("README")
        let emoji = source.appendingPathComponent("👩‍💻.swift")
        for item in [plain, space, awkward, hidden, readme, punctuated, parent, emoji] {
            try Data().write(to: item)
        }

        func selected(_ text: String, _ expected: URL?, cwd: String? = nil, line: UInt = #line) {
            let result = TerminalPaths.resolve(selection: text, directory: cwd ?? directory.path, home: home.path)
            guard result?.path == expected?.path else { print("选区解析错误，行号 \(line)，得到 \(String(describing: result))"); exit(1) }
        }
        func clicked(_ text: String, _ part: String, _ expected: URL?, line: UInt = #line) {
            guard let range = text.range(of: part) else { fatalError("测试文本无效") }
            let index = text.distance(from: text.startIndex, to: range.lowerBound)
            let result = TerminalPaths.resolve(line: text, at: index, directory: directory.path)
            guard result?.path == expected?.path else { print("点选解析错误，行号 \(line)，得到 \(String(describing: result))"); exit(1) }
        }

        func located(_ text: String, _ file: URL, _ row: Int?, _ column: Int?, line: UInt = #line) {
            let result = TerminalPaths.locate(selection: text, directory: directory.path)
            precondition(result == TerminalLocation(url: file, line: row, column: column),
                         "位置解析错误，行号 \(line)，得到 \(String(describing: result))")
        }

        located("Sources/a.swift:203:19:", plain, 203, 19)
        located("(Sources/a.swift:203:19),", plain, 203, 19)
        located("Sources/a.swift(103,8):", plain, 103, 8)
        located("Sources/a.swift(1)", plain, 1, nil)
        located(#""Sources/示例 文件.swift":12:7:"#, space, 12, 7)
        located("「Sources/示例 文件.swift:12:3」", space, 12, 3)
        located("Sources/示例 文件.swift:42", space, 42, nil)
        located("Sources/示例 文件.swift", space, nil, nil)
        located(awkward.absoluteString + ":52:2", awkward, 52, 2)
        located("Sources:5", source, nil, nil)
        located("Sources/a.swift:0:4", plain, nil, nil)
        located("Sources/a.swift:5:0", plain, 5, nil)
        located("Sources/a.swift:9999999999:1", plain, nil, nil)
        let realSuffix = source.appendingPathComponent("a.swift:2:6")
        try Data().write(to: realSuffix)
        located("Sources/a.swift:2:6:", realSuffix, nil, nil)
        let bareSuffix = directory.appendingPathComponent("README:3")
        try Data().write(to: bareSuffix)
        located("README:3:", bareSuffix, nil, nil)
        let error = #"错误 "Sources/示例 文件.swift":09:07: test"#
        for point in ["文件", ":09", "07:"] {
            let hit = error.distance(from: error.startIndex, to: error.range(of: point)!.lowerBound)
            precondition(TerminalPaths.locate(line: error, at: hit, directory: directory.path)
                         == TerminalLocation(url: space, line: 9, column: 7))
        }

        selected(plain.path, plain)
        selected(plain.path, plain, cwd: "")
        selected("Sources", source)
        selected("./Sources/a.swift", plain)
        selected("Sources/../README", readme)
        selected("../README", parent)
        selected("README", readme)
        selected("README!", punctuated)
        selected("~/.zshrc", hidden)
        selected("~", home)
        selected("  Sources/示例 文件.swift  ", space)
        selected("'Sources/示例 文件.swift'", space)
        selected(#"Sources/示例\ 文件.swift"#, space)
        selected(##"Sources/价格\ \#50%\ \(原稿\).md"##, awkward)
        selected("“\(space.path)”", space)
        selected("Sources/价格 #50% (原稿).md", awkward)
        selected("Sources/a.swift(103,8):", plain)
        selected("Sources/a.swift:203:19:", plain)
        selected("(Sources/a.swift:103:4),", plain)
        selected("【Sources/a.swift】。", plain)
        selected("「Sources/示例 文件.swift:12:3」", space)
        selected("(\"Sources/示例 文件.swift:12:3\"),", space)
        selected("Sources/:33", nil)
        selected("Sources/,", nil)
        selected(#"'Sources/it'\''s here.swift'"#, apostrophe)
        clicked(#"cat 'Sources/it'\''s here.swift' README"#, "here", apostrophe)
        selected(awkward.absoluteString, awkward)
        selected("FILE://LOCALHOST" + space.path(percentEncoded: true), space)
        selected("file:" + plain.path(percentEncoded: true), plain)
        let link = directory.appendingPathComponent("home", isDirectory: true)
        try fm.createSymbolicLink(at: link, withDestinationURL: home)
        selected("home/../README", parent)
        selected("home", link)
        let fileLink = directory.appendingPathComponent("linked.swift")
        try fm.createSymbolicLink(at: fileLink, withDestinationURL: plain)
        selected("linked.swift", fileLink)
        let pipe = directory.appendingPathComponent("README,")
        guard mkfifo(pipe.path, S_IRUSR | S_IWUSR) == 0 else { throw POSIXError(.EIO) }
        try fm.createSymbolicLink(at: directory.appendingPathComponent("linked-pipe"), withDestinationURL: pipe)
        selected("README,", nil) // 已存在的 FIFO 不能退回到普通文件 README。
        selected("linked-pipe", nil)
        selected(pipe.absoluteString, nil)
        let local = UInt32(MNT_LOCAL)
        precondition(TerminalPaths.accepts(mode: S_IFREG | S_IRUSR, volumeFlags: local))
        precondition(TerminalPaths.accepts(mode: S_IFDIR, volumeFlags: local))
        precondition(!TerminalPaths.accepts(mode: S_IFREG, volumeFlags: 0))
        precondition(!TerminalPaths.accepts(mode: S_IFDIR, volumeFlags: 0))
        for mode in [S_IFCHR, S_IFBLK, S_IFSOCK, S_IFIFO, S_IFLNK] {
            precondition(!TerminalPaths.accepts(mode: mode, volumeFlags: local))
        }

        let row = #"前缀 👨‍👩‍👧‍👧\#tREADME  "Sources/示例 文件.swift":42:7: error Sources/a.swift"#
        clicked(row, "README", readme)
        clicked(row, "  ", nil)
        clicked(row, " 文件", space)
        clicked(row, ":42", space)
        clicked(row, "a.swift", plain)
        clicked(row, "error", nil)
        clicked("→ Sources/👩‍💻.swift:12:3", "👩‍💻", emoji)
        clicked("(«提示») 'Sources/示例 文件.swift',", "示例", space)
        clicked(#"some Sources/示例\ 文件.swift:1:2: error"#, "文件", space)
        clicked("  \(awkward.absoluteString) ", "file:", awkward)
        clicked("Sources/a.swift missing/README README", "missing", nil)
        clicked("README \u{1b}[31m", "README", nil)

        selected("", nil)
        selected("  ", nil)
        selected("\"\"", nil)
        selected("''", nil)
        selected("file://localhost", nil)
        selected("README", nil, cwd: "")
        selected("README", nil, cwd: "relative")
        selected("README", nil, cwd: directory.path + "/missing")
        selected("missing/../README", nil)
        selected("Sources/a.swift README", nil)
        selected("README\n", nil)
        selected("\u{1b}[31mREADME", nil)
        selected("README\u{0}", nil)
        selected("README\u{202e}", nil)
        selected("~unknown/.zshrc", nil)
        selected("$HOME/.zshrc", nil)
        selected("$(pwd)/README", nil)
        selected("README; echo test", nil)
        for prefix in ["https://example.org", "ssh://host", "file://other", "file://localhost:80",
                       "file://user@localhost", "file:////host", "//host"] {
            selected(prefix + plain.path(percentEncoded: true), nil)
        }
        clicked("https://remote" + plain.path(percentEncoded: true), "a.swift", nil)
        selected("file://localhost%2Fother" + plain.path(percentEncoded: true), nil)
        for suffix in ["?download", "#fragment", "%00", "%0A", "%1b", "%ZZ"] {
            selected(plain.absoluteString + suffix, nil)
        }
        selected("file:README", nil)
        selected(String(repeating: "x", count: TerminalPaths.maxPathBytes + 1), nil)
        let long = "README " + String(repeating: "中", count: TerminalPaths.maxLineBytes)
        clicked(long, "README", nil)
        precondition(TerminalPaths.resolve(line: "README", at: -1, directory: directory.path) == nil)
        precondition(TerminalPaths.resolve(line: "README", at: 6, directory: directory.path) == nil)
        let malformed = "README" + String(repeating: ",", count: 200)
        precondition(TerminalPaths.candidates(malformed).count <= TerminalPaths.maxCandidates)
        selected(malformed, nil)
        print("终端路径检查通过 · 字符点选、整段选区、中文与转义、相对路径、本机 URL、编译位置、本地卷与文件类型限制、解析上限")
    }
}
