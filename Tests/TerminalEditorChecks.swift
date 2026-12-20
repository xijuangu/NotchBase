import Foundation

/// 所有应用 URL 和启动请求均在内存中模拟，不查询系统关联或启动真实编辑器。
@main
enum TerminalEditorChecks {
    static func main() throws {
        let folder = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
            .appendingPathComponent("build/editors14/\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("价格 #50%? ' $HOME & %2F.swift", isDirectory: false)
        try Data().write(to: file)
        let emoji = folder.appendingPathComponent("👩‍💻.swift")
        try Data().write(to: emoji)
        precondition(TerminalEditor.isLocalFile(emoji), "不得拒绝含组合表情的本地路径")
        let site = TerminalLocation(url: file, line: 42, column: 8)
        let line = TerminalLocation(url: file, line: 9, column: nil)
        let plain = TerminalLocation(url: file, line: nil, column: nil)
        let code = folder.appendingPathComponent("Visual Studio Code.app", isDirectory: true)
        let cursor = folder.appendingPathComponent("Cursor.app", isDirectory: true)
        let xcode = folder.appendingPathComponent("Xcode-beta.app", isDirectory: true)
        let apps = ["com.microsoft.VSCode": code, "com.todesktop.230313mzl4w4u92": cursor, "com.apple.dt.Xcode": xcode]

        func plan(_ editor: TerminalEditor, _ location: TerminalLocation, preferred: String? = nil,
                  installed: [String: URL]? = nil) throws -> TerminalEditor.Request {
            guard TerminalEditor.isLocalFile(location.url) else { throw TerminalEditor.Failure.invalidFile }
            return try editor.request(location, preferred: preferred, find: { (installed ?? apps)[$0] })
        }

        for (editor, expected, scheme) in [(TerminalEditor.vscode, code, "vscode"), (.cursor, cursor, "cursor")] {
            guard case let .workspace(target, app) = try plan(editor, site) else { fatalError() }
            precondition(expected == app && target.scheme == scheme && target.host == "file")
            precondition(target.path == file.path + ":42:8" && target.query == nil && target.fragment == nil)
            precondition(target.absoluteString.contains("%252F"))
            let noPosition = try plan(editor, plain)
            precondition(noPosition == .workspace(file, expected))
            guard case let .workspace(single, _) = try plan(editor, line) else { fatalError() }
            precondition(single.path == file.path + ":9:1")
        }
        let auto = try plan(.automatic, site, preferred: "com.todesktop.230313mzl4w4u92")
        let preferCursor = try plan(.cursor, site)
        precondition(auto == preferCursor)
        let fallback = try plan(.automatic, site, preferred: "com.apple.Terminal")
        let explicit = try plan(.vscode, site)
        precondition(fallback == explicit)
        let fallback2 = try plan(.automatic, site, installed: ["com.apple.dt.Xcode": xcode])
        precondition(fallback2 == .xed(xcode, ["xed", "--line", "42", file.path]))
        let direct = try plan(.xcode, plain)
        precondition(direct == .workspace(file, xcode))
        let single = try plan(.xcode, line)
        precondition(single == .xed(xcode, ["xed", "--line", "9", file.path]))
        for editor in TerminalEditor.allCases {
            do {
                _ = try plan(editor, site, installed: [:])
                fatalError("编辑器缺失时不能使用系统默认打开方式")
            } catch TerminalEditor.Failure.unavailable(let missing) {
                precondition(editor == missing)
            }
        }
        let remote = URL(string: "file://host" + file.path(percentEncoded: true))!
        precondition(!TerminalEditor.isLocalFile(remote) && !TerminalEditor.isLocalFile(folder))
        precondition(!TerminalEditor.isLocalFile(URL(string: "https://example.org/")!))
        try FileManager.default.removeItem(at: file)
        precondition(!TerminalEditor.isLocalFile(file), "打开前应重新检查失效文件")
        print("终端编辑器检查通过 · 行列、特殊字符、已知编辑器优先级、Xcode 行号、缺失应用和失效文件")
    }
}
