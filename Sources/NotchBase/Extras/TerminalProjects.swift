import Foundation

/// 保存可重新创建的项目布局。会话 ID、进程、输入和输出都不进入偏好。
struct TerminalProject: Identifiable, Equatable, Codable {
    static let limit = 8

    struct Tab: Equatable, Codable {
        let folder: URL
        let name: String
        var title: String { name.isEmpty ? (folder.lastPathComponent.isEmpty ? "/" : folder.lastPathComponent) : name }
    }

    struct Pair: Equatable, Codable {
        let first: Int
        let second: Int
        let columns: Bool
        let fraction: Double
        let maximized: Bool
    }

    let id: UUID
    let name: String
    let tabs: [Tab]
    let selection: Int
    let pair: Pair?
    let theme: TerminalTheme
    let fontSize: Int

    var actionID: String { "project." + id.uuidString }
    var layoutIcon: String {
        if let pair { return pair.columns ? "rectangle.split.2x1" : "rectangle.split.1x2" }
        return tabs.count > 1 ? "rectangle.on.rectangle" : "rectangle"
    }
    var layoutName: String {
        guard let pair else { return tabs.count > 1 ? "多标签" : "单窗口" }
        return pair.columns ? "左右分屏" : "上下分屏"
    }

    static func valid(_ text: String, limit: Int) -> Bool {
        text.count <= limit && text.utf8.count <= 256
            && text.rangeOfCharacter(from: CharacterSet.controlCharacters.union(.newlines)) == nil
    }

    static func unique(_ name: String, in list: [Self], except: UUID? = nil) -> Bool {
        !list.contains { $0.id != except && $0.name.compare(name, options: [.caseInsensitive, .widthInsensitive]) == .orderedSame }
    }

    // 载入时只做结构检查，不枚举目录，也不启动 shell。
    var valid: Bool {
        guard (1...3).contains(tabs.count), tabs.indices.contains(selection), (11...19).contains(fontSize),
              !name.trimmingCharacters(in: .whitespaces).isEmpty, Self.valid(name, limit: 24) else { return false }
        if let pair {
            guard pair.first != pair.second, tabs.indices.contains(pair.first), tabs.indices.contains(pair.second),
                  pair.fraction.isFinite, pair.fraction > 0, pair.fraction < 1 else { return false }
        }
        return tabs.allSatisfy {
            let url = $0.folder
            return url.isFileURL && ["", "localhost"].contains(url.host ?? "") && url.user == nil
                && url.port == nil && url.password == nil && url.fragment == nil && url.query == nil
                && url.path.hasPrefix("/") && !url.path.hasPrefix("//") && url.path.utf8.count <= 4096
                && url.path.rangeOfCharacter(from: CharacterSet.controlCharacters.union(.newlines)) == nil
                && Self.valid($0.name, limit: 24)
        }
    }

    static func validated(_ list: [Self]) -> [Self] {
        var result: [Self] = []
        for item in list where item.valid {
            guard result.count < limit else { break }
            if !result.contains(where: { $0.id == item.id }), unique(item.name, in: result) { result.append(item) }
        }
        return result
    }

    @MainActor
    var missing: Tab? { tabs.first { !TerminalSession.accepts($0.folder) } }

    @MainActor
    func split(for sessions: [TerminalSession]) -> TerminalSplit? {
        guard let pair, sessions.count == tabs.count, valid else { return nil }
        return TerminalSplit(first: sessions[pair.first].id, second: sessions[pair.second].id,
                             direction: pair.columns ? .columns : .rows,
                             maximized: pair.maximized, fraction: pair.fraction)
    }
}

extension TerminalModule {
    var launchProject: TerminalProject? { options.projects.first { $0.id == options.launchProject } }

    /// 只由用户主动调用。记录本地进程的实际工作目录，重命名与分屏顺序独立于标签的排列。
    func captureProject(named name: String, replacing id: UUID? = nil) throws -> TerminalProject {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, TerminalProject.valid(name, limit: 24) else { throw ProjectError("请填写不超过 24 个字的单行名称") }
        guard TerminalProject.unique(name, in: options.projects, except: id) else { throw ProjectError("已有同名工作区") }
        if let id {
            guard options.projects.contains(where: { $0.id == id }) else { throw ProjectError("此工作区已删除") }
        } else if options.projects.count >= TerminalProject.limit { throw ProjectError("工作区已满，请先删除或更新已有工作区") }
        guard let position = tabs.firstIndex(where: { $0.id == selection }) else { throw ProjectError("先打开一个终端标签") }
        var layout: TerminalProject.Pair?
        if let split, let first = tabs.firstIndex(where: { $0.id == split.first }),
           let second = tabs.firstIndex(where: { $0.id == split.second }) {
            layout = .init(first: first, second: second, columns: split.direction == .columns,
                           fraction: split.fraction, maximized: split.maximized)
        }
        let items: [TerminalProject.Tab] = try tabs.map { tab in
            guard let cwd = tab.projectDirectory, TerminalSession.accepts(cwd) else {
                throw ProjectError("无法读取「\(tab.displayName)」的目录，请先关闭已退出的标签或检查目录")
            }
            return .init(folder: cwd, name: tab.nickname)
        }
        let result = TerminalProject(id: id ?? UUID(), name: name, tabs: items, selection: position,
                                     pair: layout, theme: options.theme, fontSize: options.fontSize)
        guard result.valid else { throw ProjectError("无法保存此布局，请检查目录和标签名") }
        return result
    }

    @discardableResult
    func saveProject(named name: String, replacing id: UUID? = nil) throws -> TerminalProject {
        let project = try captureProject(named: name, replacing: id)
        if let index = options.projects.firstIndex(where: { $0.id == project.id }) {
            options.projects[index] = project
        } else {
            options.projects.append(project)
        }
        return project
    }

    func removeProject(_ id: UUID) {
        var next = options
        next.projects.removeAll { $0.id == id }
        if next.launchProject == id { next.launchProject = nil }
        options = next
    }

    struct ProjectError: LocalizedError {
        let errorDescription: String?
        init(_ text: String) { errorDescription = text }
    }
}
