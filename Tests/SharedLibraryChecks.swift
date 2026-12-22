import SwiftUI

@MainActor
private final class Existing: NotchModule {
    let id: String
    let icon = "folder"
    let title = "已有模块"
    init(_ id: String) { self.id = id }
    func makeExpandedView() -> AnyView { AnyView(EmptyView()) }
}

@main @MainActor
enum SharedLibraryChecks {
    static func main() async throws {
        let suite = "dev.notchbase.shared-tests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        func card(_ version: Int, author: String = "作者", text: String = "  你好\n") -> SharedCard {
            SharedCard(format: 1, id: "org.example.demo", title: "示例", author: author, version: version, items: [
                .init(kind: .clock, title: "上海", value: "Asia/Shanghai"),
                .init(kind: .copy, title: "问候", value: text),
                .init(kind: .link, title: "文档", value: "https://docs.example.org/")
            ])
        }
        let original = card(1), upgrade = card(2, text: "再见")
        let registry = ModuleRegistry(defaults: defaults)
        let library = ModuleLibrary(registry: registry, defaults: defaults)
        let file = folder.appendingPathComponent("演示 模块.notchmodule")
        func openFile() async throws {
            library.open([file])
            let deadline = ContinuousClock.now + .seconds(5)
            while library.reading && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
            precondition(!library.reading)
        }

        library.open([file, file])
        precondition(library.review == nil && library.error != nil)
        try Data("{}".utf8).write(to: file)
        try await openFile()
        precondition(library.review == nil && library.error != nil)
        try JSONEncoder().encode(original).write(to: file)
        try await openFile()
        let cancelled = library.review!
        precondition(cancelled.card == original && cancelled.prior == nil && registry.modules.isEmpty)
        precondition(!library.open([file]) && library.review?.id == cancelled.id)
        library.review = nil
        try await openFile()
        let request = library.review!
        precondition(!library.confirm(cancelled) && registry.modules.isEmpty)
        // 预览后文件被替换，仍只安装已确认的内容。
        try JSONEncoder().encode(upgrade).write(to: file)
        precondition(library.confirm(request) && !library.confirm(request))
        let installed = registry.modules[0] as! SharedCardModule
        precondition(installed.card == original && registry.isEnabled(installed))
        let source = try SharedCard.read(file)
        precondition(source == upgrade && library.lastImport?.moduleID == installed.id && library.lastImport?.result == "已安装")

        library.inspect(original)
        let duplicate = library.review!
        precondition(duplicate.installed && !library.confirm(duplicate))
        library.review = nil
        for conflict in [card(1, text: "变更"), card(2, author: "另一作者")] {
            library.inspect(conflict)
            precondition(library.error != nil && library.review == nil && registry.modules[0] === installed)
        }

        let layout = PageLayout(defaults: defaults)
        layout.setPageCount(2)
        layout.setPageIndex(1, forModuleID: installed.id)
        registry.setEnabled(false, for: installed)
        registry.shutdown()
        let fresh = ModuleRegistry(defaults: defaults)
        let reopened = ModuleLibrary(registry: fresh, defaults: defaults)
        reopened.restore()
        let saved = fresh.modules[0] as! SharedCardModule
        precondition(saved.card == original && !fresh.isEnabled(saved))
        reopened.inspect(upgrade)
        let update = reopened.review!
        precondition(update.prior == original && reopened.confirm(update))
        precondition(reopened.lastImport?.result == "已更新" && reopened.lastImport?.requestID == update.id)
        let updated = fresh.modules[0] as! SharedCardModule
        precondition(updated.card == upgrade && !fresh.isEnabled(updated))
        precondition(PageLayout(defaults: defaults).pageIndex(forModuleID: updated.id) == 1)
        reopened.remove(saved, from: layout)
        precondition(fresh.modules[0] === updated)
        reopened.inspect(original)
        precondition(reopened.review == nil && reopened.error != nil)
        reopened.inspect(card(3))
        let expired = reopened.review!
        reopened.remove(updated, from: layout)
        precondition(layout.pageIndex(forModuleID: updated.id) == 0)
        precondition(defaults.stringArray(forKey: "modules.order")?.contains(updated.id) != true)
        precondition(defaults.dictionary(forKey: "modules.enabledOverrides")?[updated.id] == nil)
        precondition(!reopened.confirm(expired) && fresh.modules.isEmpty && fresh.removedBundles.isEmpty)
        let empty = ModuleRegistry(defaults: defaults)
        let third = ModuleLibrary(registry: empty, defaults: defaults)
        third.restore()
        precondition(empty.modules.isEmpty)
        third.inspect(original)
        let pending = third.review!
        let reserved = Existing(original.moduleID)
        precondition(empty.register(reserved) && !third.confirm(pending))
        third.inspect(original)
        precondition(third.review == nil && third.error != nil && empty.modules[0] === reserved)

        // 用替身记录剪贴板和浏览器操作。
        var copies: [String] = [], links: [URL] = []
        let spy = SharedCardModule(card: original, copy: { copies.append($0); return true },
                                  openURL: { links.append($0); return true })
        precondition(!spy.perform(1) && fresh.register(spy))
        fresh.setEnabled(true, for: spy)
        precondition(!spy.perform(-1) && !spy.perform(0) && !spy.perform(3))
        precondition(spy.perform(1) && spy.perform(2))
        reopened.inspect(upgrade)
        precondition(reopened.confirm(reopened.review!))
        precondition(!spy.perform(1) && !spy.perform(2) && !fresh.isEnabled(spy))
        precondition(copies == [original.items[1].value] && links.map(\.absoluteString) == [original.items[2].value])

        // 重新启动后保留安装顺序。
        let appended = SharedCard(format: 1, id: "aa.example.demo", title: "后装", author: "示例", version: 1, items: original.items)
        reopened.inspect(appended)
        precondition(reopened.confirm(reopened.review!))
        let again = ModuleRegistry(defaults: defaults)
        ModuleLibrary(registry: again, defaults: defaults).restore()
        precondition(again.modules.map(\.id) == [original.moduleID, appended.moduleID])

        let date = ISO8601DateFormatter().date(from: "2025-03-09T10:30:00Z")!
        func clock(_ zone: String, _ local: String) -> (String, String) {
            SharedCardModule.clock(date, zone: TimeZone(identifier: zone)!, local: TimeZone(identifier: local)!)
        }
        precondition(clock("Pacific/Kiritimati", "UTC") == ("明天", "00:30"))
        precondition(clock("UTC", "Pacific/Kiritimati") == ("昨天", "10:30"))
        precondition(clock("America/New_York", "Pacific/Honolulu") == ("今天", "06:30"))
        print("共享卡片通过 · 异步读取、取消、快照确认、重复与重名、停用升级、重启、移除、过期动作及跨天时钟")
    }
}
