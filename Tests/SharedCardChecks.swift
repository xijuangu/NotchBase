import Foundation
import Darwin

@main
struct SharedCardChecks {
    static func main() throws {
        struct Contract: Decodable {
            let name: String
            let valid: Bool
            let json: String
        }
        let cases = try Data(contentsOf: URL(fileURLWithPath: "Tests/Contracts/cards.json"))
        for sample in try JSONDecoder().decode([Contract].self, from: cases) {
            let parsed = try? SharedCard.parse(Data(sample.json.utf8))
            precondition((parsed != nil) == sample.valid, "跨端格式用例 \(sample.name)")
        }
        for file in ["WorldClock", "Markdown", "NotchBase"] {
            let url = URL(fileURLWithPath: "Examples/SharedCards/" + file + ".notchmodule")
            let card = try SharedCard.read(url)
            let encoded = try JSONEncoder().encode(card)
            let reopened = try SharedCard.parse(encoded)
            precondition(card == reopened && reopened.items.count == 3)
        }
        typealias Row = SharedCard.Item
        let rows = [
            Row(kind: .clock, title: "上海", value: "Asia/Shanghai"),
            Row(kind: .link, title: "文档", value: "https://docs.example.org/doc/%E6%96%87?a=1#read"),
            Row(kind: .copy, title: "引文", value: "\t引号 \"，冒号 :，反斜杠 \\，括号 [},]\n第二行 ☕")
        ]
        func make(_ items: [Row], format: Int = 1, id: String = "org.example.card-1", title: String = "我的卡片",
                  author: String = "作者", version: Int = 1) -> SharedCard {
            SharedCard(format: format, id: id, title: title, author: author, version: version, items: items)
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        let card = make(rows)
        let fixture = try Data(contentsOf: URL(fileURLWithPath: "Tests/Contracts/MacExport.notchmodule"))
        let exported = try card.exportedData()
        precondition(exported == fixture, "macOS 导出格式变化，请复查 Windows 兼容样例")
        let data = try encoder.encode(card)
        let parsed = try SharedCard.parse(data)
        precondition(parsed == card && parsed.moduleID == "shared.org.example.card-1")
        let limit = data + Data(repeating: 32, count: 16 * 1024 - data.count)
        let padded = try SharedCard.parse(limit)
        precondition(padded == card)
        func rejected(_ operation: () throws -> SharedCard, line: UInt = #line) {
            do {
                _ = try operation()
                fatalError("不应接收测试文件，第 \(line) 行")
            } catch {
                precondition((error as? LocalizedError)?.errorDescription?.isEmpty == false, "需要本地化提示")
            }
        }
        func invalid(_ card: SharedCard, line: UInt = #line) {
            rejected({ try SharedCard.parse(try encoder.encode(card)) }, line: line)
        }
        let raw = String(decoding: data, as: UTF8.self)
        for modified in [
            raw.replacingOccurrences(of: "\"author\" :", with: "\"author\":\"李\", \"author\" :"),
            raw.replacingOccurrences(of: "\"id\" :", with: "\"script\":{}, \"id\" :"),
            raw.replacingOccurrences(of: "\"kind\" :", with: "\"extra\":[], \"kind\" :"),
            raw.replacingOccurrences(of: "\"kind\" :", with: "\"kind\":\"clock\", \"kind\" :"),
            raw.replacingOccurrences(of: "\"copy\"", with: "\"shell\""),
            raw.replacingOccurrences(of: "\"format\" : 1", with: "\"format\":1.0"),
            raw.replacingOccurrences(of: "\"format\" : 1", with: "\"format\":true"),
            raw.replacingOccurrences(of: "\"version\" : 1", with: "\"version\":1e2"),
            raw.replacingOccurrences(of: "\"id\"", with: "\"unknown\""),
            raw.dropLast() + ", }", raw + "\n{}"
        ] {
            precondition(modified != raw)
            rejected { try SharedCard.parse(Data(modified.utf8)) }
        }
        rejected { try SharedCard.parse(Data([0xff])) }
        rejected { try SharedCard.parse(limit + Data([32])) }
        invalid(make(rows, format: 2))
        invalid(make(rows, version: 0))
        invalid(make([]))
        invalid(make(Array(repeating: rows[0], count: 7)))
        for id in ["app", "org.Example", "org.2app", "org..app", ".org", "org.", "org.bad-", "org.-bad",
                   "org.应用", "org/a.module", "org.app\n", "org." + String(repeating: "m", count: 78)] {
            invalid(make(rows, id: id))
        }
        for title in ["", " ", " leading", "标题\n", "标\u{202e}题", "标题\u{200B}", String(repeating: "字", count: 33)] {
            invalid(make(rows, title: title))
            invalid(make(rows, author: title))
            invalid(make([Row(kind: .copy, title: title, value: "卡片")]))
        }
        let copy = String(repeating: "é", count: 256)
        for value in ["", "\t\n", copy + "1", "\u{1b}c", "a\rb", "a\0b", "a\u{2066}b", "a\u{200d}b", "a\u{2029}b"] {
            invalid(make([Row(kind: .copy, title: "文字", value: value)]))
        }
        for zone in ["UTC", "Etc/UTC", "Europe/London", "Asia/Kolkata", "America/New_York"] {
            let sample = make([Row(kind: .clock, title: "时间", value: zone),
                               Row(kind: .copy, title: "文本", value: copy)])
            let result = try SharedCard.parse(encoder.encode(sample))
            precondition(result == sample)
        }
        for zone in ["", "GMT+5", "not/a/zone", "../Asia/Shanghai", "Asia/Shanghai\0"] {
            invalid(make([Row(kind: .clock, title: "时间", value: zone)]))
        }
        for link in [rows[1].value, "https://EXAMPLE.com", "https://a-b.org/abc?a=1&b=2",
                     "https://www.example.org/sample%20file", "https://example.org/#anchor"] {
            precondition(SharedCard.validatedURL(link)?.absoluteString == link)
        }
        for address in [
            "http://example.org", "file:///path", "javascript:void(0)", "data:text/plain,hello",
            "https://user:password@host.org", "https://@host.org", "https://example.org:8443",
            "https://example.org:", "https://.example.org", "https://-bad.org", "https://host.org.",
            "https://localhost", "https://machine.local", "https://localhost.example.org", "https://router.home.arpa",
            "https://a.internal", "https://127.0.0.1", "https://0x7f000001", "https://192.168.1.3", "https://[::1]",
            "https://2130706433", "https://%65xample.org", "https://xn--e1afmkfd.org", "https://例子.org",
            "https://example.org/#%0A", "https://example.org/%E2%80%AE", "https://example.org/%5c",
            "https://example.org/extra space", "https://example.org/\\file", "https://example.org/%zz",
            "https://example.org/" + String(repeating: "a", count: 1024)
        ] {
            precondition(SharedCard.validatedURL(address) == nil, "不应接受 \(address)")
            invalid(make([Row(kind: .link, title: "网址", value: address)]))
        }

        let fm = FileManager.default
        let directory = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: directory) }
        let file = directory.appendingPathComponent("世界时钟 1.notchmodule")
        try limit.write(to: file)
        let imported = try SharedCard.read(file)
        precondition(imported == card)
        let untouched = try Data(contentsOf: file)
        precondition(untouched == limit)
        let shortcut = directory.appendingPathComponent("shortcut.notchmodule")
        try fm.createSymbolicLink(at: shortcut, withDestinationURL: file)
        rejected { try SharedCard.read(shortcut) }
        let pipe = directory.appendingPathComponent("pipe.notchmodule")
        precondition(mkfifo(pipe.path, 0o600) == 0)
        rejected { try SharedCard.read(pipe) }
        let folder = directory.appendingPathComponent("folder.notchmodule")
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        rejected { try SharedCard.read(folder) }
        let wrongExtension = file.appendingPathExtension("json")
        try data.write(to: wrongExtension)
        rejected { try SharedCard.read(wrongExtension) }
        rejected { try SharedCard.read(URL(string: "https://example.org/card.notchmodule")!) }
        rejected { try SharedCard.read(URL(string: "file://invalid/path.notchmodule")!) }
        rejected { try SharedCard.read(URL(string: "file://reader@localhost" + file.path)!) }
        rejected { try SharedCard.read(URL(string: file.absoluteString + "#card")!) }
        try (limit + Data([32])).write(to: file)
        rejected { try SharedCard.read(file) }
        print("共享卡片格式通过 · 三种内容、严格字段、大小上限、隐藏字符、域名与地址限制、符号链接和管道")
    }
}
