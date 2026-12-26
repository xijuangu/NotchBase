import NotchBaseSDK
import SwiftUI

@MainActor
final class PagesModule: AdaptiveCardModule, ConfigurableModule, ModuleActionProviding,
                         TextDropReceiving, CompactNoticeProviding, ShelfRestoring,
                         ModuleWithTemporaryWork, ObservableObject {
    let id = "org.example.pages"
    let title = "分组清单"
    let summary = "按页勾选待办，全部完成后提醒"
    let icon = "checklist"
    let resetDescription = "恢复每页项数和数量显示，保留所有待办。"
    let removalDescription = "删除本机保存的待办和勾选状态。"
    var editorCloseWarning: String? { draft.isEmpty ? nil : "新增的待办尚未保存。" }
    var disableWarning: String? { editorCloseWarning }
    var quitWarning: String? { editorCloseWarning }
    var replacementWarning: String? { editorCloseWarning }

    struct Item: Identifiable, Codable {
        var id = UUID()
        let title: String
        var done = false
    }

    struct Options: Codable, Equatable {
        static let sizes = [2, 4, 6]
        var pageSize = sizes[0]
        var showCount = true
    }

    private struct Checklist: Codable {
        static let maxItems = 100
        static let maxLength = 200
        var items: [Item] = []
        var announced = false

        var valid: Bool {
            items.count <= Self.maxItems && Set(items.map(\.id)).count == items.count &&
                items.allSatisfy { !$0.title.isEmpty && $0.title.utf16.count <= Self.maxLength }
        }
    }

    private weak var host: (any ModuleHost)?
    private let snapshot: ShelfSnapshot
    private let settings: ModuleSettingsStore<Options>
    @Published private var list = Checklist()
    @Published private(set) var warning: String?
    @Published private(set) var ready = false
    @Published private(set) var page = 0
    @Published private(set) var options: Options
    @Published var draft = ""

    init(directory: URL? = nil, defaults: UserDefaults = .standard) {
        snapshot = ShelfSnapshot(id, directory: directory)
        settings = ModuleSettingsStore(id, initial: Options(), defaults: defaults)
        let saved = settings.load()
        options = Options.sizes.contains(saved.pageSize) ? saved : settings.initial
    }

    var items: [Item] { list.items }
    var pageSize: Int { options.pageSize }
    var pageCount: Int { max(1, (items.count + pageSize - 1) / pageSize) }
    var visible: ArraySlice<Item> { items.dropFirst(page * pageSize).prefix(pageSize) }
    func turnPage(forward: Bool) { page = (page + (forward ? 1 : pageCount - 1)) % pageCount }

    func connect(to host: any ModuleHost) { self.host = host }

    func activationDidChange(isActive: Bool) {
        ready = false
        page = 0
        draft = ""
        list = Checklist()
        warning = nil
        guard isActive else { host = nil; return }
        load()
    }

    private func load() {
        do {
            let stored = try snapshot.load()
            if let value = stored.first {
                guard stored.count == 1 else { throw CocoaError(.fileReadCorruptFile) }
                let storedList = try JSONDecoder().decode(Checklist.self, from: Data(value.utf8))
                guard storedList.valid else { throw CocoaError(.fileReadCorruptFile) }
                list = storedList
            }
            ready = true
            warning = nil
        } catch {
            warning = "读取清单失败。请检查本机副本后重试。"
        }
    }

    func discardRestoredContent() -> Bool {
        do { try snapshot.save([]) }
        catch { warning = "删除本机清单失败，请检查写入权限后重试。"; return false }
        list = Checklist()
        page = 0
        return true
    }

    // 勾选状态和提醒记录一起落盘。保存失败时，界面仍显示上一次成功保存的内容。
    @discardableResult
    private func save(_ next: Checklist) -> Bool {
        guard ready else { return false }
        do {
            let values = next.items.isEmpty ? [] : [String(decoding: try JSONEncoder().encode(next), as: UTF8.self)]
            try snapshot.save(values)
            list = next
            page = min(page, pageCount - 1)
            warning = nil
            return true
        } catch {
            warning = "清单未保存。请检查磁盘空间和写入权限后重试。"
            return false
        }
    }

    func receiveText(_ text: String) -> Bool {
        guard ready else { return false }
        let titles = text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard !titles.isEmpty else { warning = "请填写至少一项待办。"; return false }
        guard titles.count <= Checklist.maxItems - items.count else {
            warning = "清单最多 \(Checklist.maxItems) 项。请清理已完成的待办，或减少新增项。"
            return false
        }
        if let index = titles.firstIndex(where: { $0.utf16.count > Checklist.maxLength }) {
            warning = "请缩短第 \(index + 1) 项。每项最多 \(Checklist.maxLength) 个字符，表情可能占多格。"
            return false
        }
        return save(Checklist(items: items + titles.map { Item(title: $0) }))
    }

    func setDone(_ done: Bool, for id: UUID) {
        guard let index = items.firstIndex(where: { $0.id == id }), items[index].done != done else { return }
        var next = list
        next.items[index].done = done
        let announce = !next.announced && next.items.allSatisfy(\.done)
        if announce { next.announced = true }
        if save(next), announce {
            (host as? any CompactNoticeDelivery)?.post(.init(left: .init(icon: .check, text: "清单已完成")), kind: .result)
        }
    }

    func finishEditing(save: Bool) {
        guard !save || receiveText(draft) else { return }
        draft = ""
        warning = nil
        host?.dismissEditor()
    }

    var moduleActions: [ModuleAction] {
        guard ready else {
            guard warning != nil else { return [] }
            return [.init(id: "retry", title: "重试读取", icon: "arrow.clockwise") { [weak self] in self?.load() }]
        }
        let add = ModuleAction(id: "add", title: "新增待办", icon: "plus") { [weak self] in
            guard let self, ready else { return }
            if host?.presentEditor(title: "新增待办", content: AnyView(AddItems(model: self))) != true {
                warning = "请检查已打开的编辑窗口，稍后重试。"
            }
        }
        var actions = [add]
        if let next = items.first(where: { !$0.done }) {
            actions.append(.init(id: "complete", title: "完成下一项", icon: "checkmark") { [weak self] in
                self?.setDone(true, for: next.id)
            })
        }
        if items.contains(where: \.done) {
            actions.append(.init(id: "clear", title: "清理已完成", icon: "trash") { [weak self] in
                guard let self else { return }
                var next = list
                next.items.removeAll(where: \.done)
                save(next)
            })
        }
        return actions
    }

    func makeExpandedView() -> AnyView { AnyView(ListCard(model: self)) }
    func makeCompactLeadingView() -> AnyView? {
        guard options.showCount, ready else { return nil }
        return AnyView(CompactSummary(model: self, title: "清单") { "\($0.items.filter { !$0.done }.count) 项" })
    }

    func makeSettingsView() -> AnyView {
        AnyView(ListSettings(model: self, draft: options))
    }

    func apply(_ draft: Options) {
        guard Options.sizes.contains(draft.pageSize) else { return }
        settings.save(draft)
        options = draft
        page = min(page, pageCount - 1)
    }

    func restoreDefaults() { apply(settings.initial) }
}
