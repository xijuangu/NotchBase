import Foundation

/// Verify the bytes exported after a Windows UI install and update, with the shipping Swift parser.
@main
struct WindowsExportChecks {
    static func main() throws {
        guard CommandLine.arguments.count == 2 else { fatalError("请传入 Windows 导出的共享卡片路径") }
        let card = try SharedCard.read(URL(fileURLWithPath: CommandLine.arguments[1]).standardizedFileURL)
        precondition(card.id == "dev.notchbase.worldclock" && card.version == 2)
        precondition(card.title == "协作工具" && card.author == "NotchBase")
        precondition(card.items == [
            .init(kind: .clock, title: "上海", value: "Asia/Shanghai"),
            .init(kind: .copy, title: "会议准备", value: String(repeating: "\t- 事项\n", count: 35) + "最后一行 ☕"),
            .init(kind: .link, title: "手册", value: "https://docs.example.org/doc/%E6%96%87?a=1#read")
        ])
        let exported = try JSONEncoder().encode(card)
        let restored = try SharedCard.parse(exported)
        precondition(card == restored)
        print("Windows 导出 → macOS 读取与再次导出通过")
    }
}
