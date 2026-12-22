import Darwin
import NotchBaseSDK
import SwiftUI
import UniformTypeIdentifiers

enum StatusIssue: String, Error {
    case invalid = "请检查数据格式"
    case tooLarge = "文件超过 64 KiB"
    case missing = "找不到所选文件"
    case unavailable = "暂时无法读取文件"
    case localOnly = "请选择本机的普通 JSON 文件"
}

struct StatusDocument: Decodable, Equatable, Sendable {
    enum Severity: String, Decodable { case ok, warning, error }

    struct Row: Decodable, Equatable {
        let label: String
        let percent: Int?
        let value: String?
        let status: Severity?
    }

    let title: String
    let updatedAt: Date
    let expiresAt: Date?
    let items: [Row]

    func expired(at now: Date) -> Bool { expiresAt.map { $0 <= now } ?? false }
    static let limit = 64 * 1024

    static func parse(_ data: Data) throws -> Self {
        guard data.count <= limit else { throw StatusIssue.tooLarge }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { input in
            let text = try input.singleValueContainer().decode(String.self)
            guard text.utf8.count == 20, !text.hasPrefix("0000"),
                  let date = try? Date(text, strategy: .iso8601), date.ISO8601Format() == text
            else { throw StatusIssue.invalid }
            return date
        }
        guard let fields = fieldCount(data),
              let document = try? decoder.decode(Self.self, from: data),
              plain(document.title, 40), (1...3).contains(document.items.count),
              !document.expired(at: document.updatedAt) else { throw StatusIssue.invalid }
        var expected = document.expiresAt == nil ? 3 : 4
        for row in document.items {
            guard plain(row.label, 24), (row.percent == nil) != (row.value == nil),
                  row.percent.map({ (0...100).contains($0) }) ?? true,
                  row.value.map({ plain($0, 64) }) ?? true else { throw StatusIssue.invalid }
            expected += row.status == nil ? 2 : 3
        }
        guard fields == expected else { throw StatusIssue.invalid }
        return document
    }

    private static func plain(_ text: String, _ limit: Int) -> Bool {
        (1...limit).contains(text.unicodeScalars.count) &&
        text == text.trimmingCharacters(in: .whitespacesAndNewlines) &&
        text.unicodeScalars.allSatisfy { scalar in
            switch scalar.properties.generalCategory {
            case .control, .format, .lineSeparator, .paragraphSeparator, .privateUse, .unassigned: false
            default: !scalar.properties.isDefaultIgnorableCodePoint
            }
        }
    }

    // JSONDecoder accepts duplicate keys, null optional fields, fractions like 1.0,
    // and trailing commas. Count actual keys and allow only integral numeric tokens.
    private static func fieldCount(_ data: Data) -> Int? {
        guard let source = String(data: data, encoding: .utf8) else { return nil }
        var fields = 0, quoted = false, escaped = false, comma = false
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
            case ":": fields += 1
            case "]", "}": if comma { return nil }
            case "[", "{", ",", "0"..."9": break
            default: return nil
            }
            comma = c == ","
        }
        return fields
    }
}

extension StatusDocument {
    static func accepts(_ file: URL) -> Bool {
        file.isFileURL && (file.host ?? "").isEmpty && file.user == nil && file.password == nil &&
        file.port == nil && file.query == nil && file.fragment == nil && file.pathExtension.lowercased() == "json" &&
        file.path.hasPrefix("/") && !file.path.hasPrefix("//") && !file.path.utf8.contains(0) &&
        !file.pathComponents.contains("..")
    }

    // Consult cached mount information before opening a path on a share. Verify the
    // actual descriptor again below in case a mount was replaced between calls.
    private static func onLocalMount(_ file: URL) -> Bool {
        var list: UnsafeMutablePointer<statfs>?
        let count = getmntinfo_r_np(&list, MNT_NOWAIT)
        guard count > 0, let list else { return false }
        defer { free(list) }
        let path = file.path.lowercased()
        for index in 0..<Int(count) where list[index].f_flags & UInt32(MNT_LOCAL) == 0 {
            let mount = withUnsafeBytes(of: list[index].f_mntonname) {
                String(decoding: $0.prefix(while: { $0 != 0 }), as: UTF8.self).lowercased()
            }
            if path == mount || path.hasPrefix(mount + "/") { return false }
        }
        return true
    }

    static func read(_ file: URL) throws(StatusIssue) -> Self {
        guard accepts(file), onLocalMount(file) else { throw .localOnly }
        let fd = file.withUnsafeFileSystemRepresentation { path in
            path.map { Darwin.open($0, O_RDONLY | O_NOFOLLOW_ANY | O_NONBLOCK | O_NOCTTY | O_CLOEXEC) } ?? -1
        }
        guard fd >= 0 else {
            switch errno {
            case ENOENT, ENOTDIR: throw .missing
            case ELOOP: throw .localOnly
            default: throw .unavailable
            }
        }
        defer { Darwin.close(fd) }
        var info = stat()
        var volume = statfs()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              info.st_flags & UInt32(SF_DATALESS) == 0,
              fstatfs(fd, &volume) == 0, volume.f_flags & UInt32(MNT_LOCAL) != 0 else { throw .localOnly }
        guard info.st_size <= limit else { throw .tooLarge }
        guard info.st_size > 0 else { throw .invalid }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
        guard let data = try? handle.read(upToCount: limit + 1), data.count == info.st_size else { throw .unavailable }
        guard let document = try? parse(data) else { throw .invalid }
        return document
    }
}

@MainActor
final class LocalStatusModule: ObservableObject {
    let id = "org.example.local-status"
    let title = "本地状态"
    let summary = "查看所选 JSON 文件中的额度、构建或服务状态"
    let icon = "chart.bar.doc.horizontal"

    struct Reading: Equatable {
        var document: StatusDocument?
        var issue: StatusIssue?
        var expired = false

        var notice: String? {
            if let issue {
                guard document != nil else { return issue.rawValue }
                return issue.rawValue + (expired ? " · 上次结果已过期" : " · 显示上次结果")
            }
            return expired ? "数据已过期" : nil
        }

        var alert: StatusDocument.Severity {
            if document?.items.contains(where: { $0.status == .error }) == true { return .error }
            if document?.items.contains(where: { $0.status == .warning }) == true { return .warning }
            return .ok
        }
    }

    @Published private(set) var source: URL?
    @Published private(set) var reading = Reading()
    private let settings: ModuleSettingsStore<String>
    private let interval: Duration
    private var active = false
    private var visible = false
    private var worker: Task<Void, Never>?
    private var chooser: NSOpenPanel?

    init(defaults: UserDefaults = .standard, interval: Duration = .seconds(30)) {
        self.interval = interval
        settings = ModuleSettingsStore(id, initial: "", defaults: defaults)
        let path = settings.load()
        if path.hasPrefix("/") {
            let url = URL(fileURLWithPath: path, isDirectory: false)
            if StatusDocument.accepts(url) { source = url }
        }
    }

    deinit { worker?.cancel() }

    func activationDidChange(isActive: Bool) {
        active = isActive
        if !active {
            visible = false
            stop()
            reading = Reading()
        }
    }

    func panelVisibilityDidChange(isVisible: Bool) {
        guard isVisible != visible else { return }
        visible = isVisible
        if visible { refresh() } else { worker?.cancel(); worker = nil }
    }

    private func stop() {
        worker?.cancel()
        worker = nil
        let dialog = chooser
        chooser = nil
        dialog?.cancel(nil)
    }

    func restoreDefaults() {
        stop()
        settings.save(settings.initial)
        source = nil
        reading = Reading()
    }

    func select(_ file: URL?) {
        guard let file else { return }
        guard StatusDocument.accepts(file) else {
            restoreDefaults()
            reading = Reading(issue: .localOnly)
            return
        }
        if source != file {
            worker?.cancel()
            reading = Reading()
            source = file
            settings.save(file.path)
        }
        refresh()
    }

    // Keep the file dialog independent of the transient panel that opened it.
    func choose() {
        if let chooser { chooser.makeKeyAndOrderFront(nil); return }
        let dialog = NSOpenPanel()
        dialog.title = "选择本地状态文件"
        dialog.allowedContentTypes = [.json]
        dialog.canChooseDirectories = false
        dialog.allowsMultipleSelection = false
        dialog.resolvesAliases = false
        chooser = dialog
        NSApp.activate(ignoringOtherApps: true)
        dialog.begin { [weak self, weak dialog] result in
            guard let self, let dialog, chooser === dialog else { return }
            chooser = nil
            if result == .OK { select(dialog.url) }
        }
    }

    func refresh() {
        guard active, let file = source else { return }
        worker?.cancel()
        worker = Task.detached(priority: .utility) { [weak self] in
            while !Task.isCancelled {
                let result: Result<StatusDocument, StatusIssue>
                do throws(StatusIssue) { result = .success(try StatusDocument.read(file)) }
                catch { result = .failure(error) }
                guard let pause = await self?.apply(result, from: file) else { return }
                do { try await Task.sleep(for: pause) } catch { return }
            }
        }
    }

    private func apply(_ result: Result<StatusDocument, StatusIssue>, from file: URL) -> Duration? {
        guard !Task.isCancelled, active, source == file else { return nil }
        var next = reading
        switch result {
        case .success(let document): next = Reading(document: document)
        case .failure(let issue): next.issue = issue
        }
        let now = Date()
        next.expired = next.document?.expired(at: now) == true
        if reading != next { reading = next }
        // Selecting a file from settings performs a single check while hidden.
        guard visible else { return nil }
        if let expiry = next.document?.expiresAt, expiry > now {
            return min(interval, .seconds(expiry.timeIntervalSince(now)))
        }
        return interval
    }
}

extension LocalStatusModule: ConfigurableModule {
    func makeExpandedView() -> AnyView { AnyView(StatusView(model: self, mode: .card)) }
    func makeCompactLeadingView() -> AnyView? { AnyView(StatusView(model: self, mode: .compact)) }
    func makeSettingsView() -> AnyView { AnyView(StatusView(model: self, mode: .settings)) }
}

private struct StatusView: View {
    enum Mode { case card, compact, settings }
    @ObservedObject var model: LocalStatusModule
    let mode: Mode

    var body: some View {
        switch mode {
        case .compact: compact
        case .settings: settings
        case .card: card
        }
    }

    private var settings: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let file = model.source {
                Label(file.lastPathComponent, systemImage: "doc")
                    .lineLimit(1).truncationMode(.middle).help(file.path)
            }
            Text("选择 64 KiB 以内的本机 JSON 文件。卡片或紧凑指示可见时，每 30 秒刷新。")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button(model.source == nil ? "选择文件…" : "重新选择…") { model.choose() }
                if model.source != nil { Button("清除选择") { model.restoreDefaults() } }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let file = model.source {
                HStack(spacing: 12) {
                    Text(verbatim: model.reading.document?.title ?? file.lastPathComponent)
                        .font(.headline).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Button("重选…") { model.choose() }.foregroundStyle(.secondary)
                    Button { model.refresh() } label: {
                        Image(systemName: "arrow.clockwise").frame(width: 24, height: 24).contentShape(Rectangle())
                    }
                    .accessibilityLabel("刷新本地状态").help("刷新")
                }
                .buttonStyle(.plain)
                if let document = model.reading.document {
                    ForEach(document.items.indices, id: \.self) { index in row(document.items[index]) }
                    Text("更新于 \(document.updatedAt.formatted(date: .abbreviated, time: .shortened))")
                        .font(.caption).foregroundStyle(.secondary)
                } else if model.reading.issue == nil {
                    ModuleUI.status("正在读取…")
                }
            } else {
                HStack {
                    ModuleUI.status("查看额度、构建进度或服务状态")
                    Spacer()
                    ModuleUI.actionButton("选择文件…", primary: true) { model.choose() }
                }
            }
            if let notice = model.reading.notice { ModuleUI.status(notice, warning: true) }
        }
    }

    private func row(_ item: StatusDocument.Row) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                if let status = item.status { symbol(status) }
                Text(verbatim: item.label).foregroundStyle(.secondary).help(item.label)
                Spacer(minLength: 6)
                let value = item.percent.map { "\($0)%" } ?? item.value ?? ""
                Text(verbatim: value).fontWeight(.medium).monospacedDigit().help(value)
            }
            .lineLimit(1)
            if let percent = item.percent { ModuleUI.progress(Double(percent) / 100, label: item.label) }
        }
    }

    @ViewBuilder private func symbol(_ status: StatusDocument.Severity) -> some View {
        switch status {
        case .ok: Image(systemName: "checkmark.circle.fill").foregroundStyle(.mint).accessibilityLabel("正常")
        case .warning: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).accessibilityLabel("需留意")
        case .error: Image(systemName: "xmark.circle.fill").foregroundStyle(.red).accessibilityLabel("有异常")
        }
    }

    @ViewBuilder private var compact: some View {
        let reading = model.reading
        if let notice = reading.notice {
            Image(systemName: reading.issue == nil ? "clock.badge.exclamationmark" : "exclamationmark.circle.fill")
                .foregroundStyle(.orange).accessibilityLabel(notice).help(notice)
        } else if reading.alert != .ok {
            symbol(reading.alert)
        } else if let first = reading.document?.items.first {
            if let percent = first.percent {
                ModuleUI.compactRing(Double(percent) / 100, label: first.label)
            } else { symbol(.ok) }
        } else {
            Image(systemName: model.icon).accessibilityLabel(model.source == nil ? "未选文件" : "读取中")
        }
    }
}
