import SwiftUI

/// 保存新会话的启动目录和窗口外观。nil 目录沿用当前用户的主目录。
struct TerminalProfile: Identifiable, Equatable, Codable {
    static let limit = 6
    static let nameLimit = 20

    var id = UUID()
    var name: String
    let folder: URL?
    let theme: TerminalTheme
    let fontSize: Int

    fileprivate static func nameError(_ name: String, in profiles: [Self]) -> String? {
        guard profiles.count < limit else { return "最多保存 \(limit) 个档案" }
        guard !name.isEmpty else { return "请输入名称" }
        guard name.count <= nameLimit else { return "名称最多 \(nameLimit) 个字" }
        guard name.rangeOfCharacter(from: CharacterSet.controlCharacters.union(.newlines)) == nil else {
            return "请使用单行名称"
        }
        if profiles.contains(where: { $0.name.compare(name, options: [.caseInsensitive, .widthInsensitive]) == .orderedSame }) {
            return "这个名称已使用"
        }
        return nil
    }

    /// 恢复偏好只检查数据本身，不探测外接盘等暂时不可用的目录。
    static func validated(_ profiles: [Self]) -> [Self] {
        var result: [Self] = []
        for var profile in profiles {
            if result.count == limit { break }
            profile.name = profile.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard nameError(profile.name, in: result) == nil,
                  !result.contains(where: { $0.id == profile.id }),
                  (11...19).contains(profile.fontSize) else { continue }
            if let folder = profile.folder {
                guard folder.isFileURL, ["", "localhost"].contains(folder.host ?? "") else { continue }
            }
            result.append(profile)
        }
        return result
    }

    fileprivate func matches(_ options: TerminalModule.Options) -> Bool {
        folder == options.folder && theme == options.theme && fontSize == options.fontSize
    }
}

extension TerminalModule {
    @discardableResult
    func saveProfile(named name: String) -> Bool {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard TerminalProfile.nameError(clean, in: options.profiles) == nil,
              TerminalSession.accepts(folder) else { return false }
        let profile = TerminalProfile(name: clean, folder: options.folder, theme: options.theme, fontSize: options.fontSize)
        options.profiles.append(profile)
        return true
    }

    /// 一次性更新偏好，避免目录不可用时只变更外观。永远不向运行中的 PTY 写入命令。
    @discardableResult
    func applyProfile(_ id: UUID) -> Bool {
        guard let profile = options.profiles.first(where: { $0.id == id }),
              TerminalSession.accepts(profile.folder ?? FileManager.default.homeDirectoryForCurrentUser) else { return false }
        var next = options
        next.folder = profile.folder
        next.theme = profile.theme
        next.fontSize = profile.fontSize
        options = next
        return true
    }

    @discardableResult
    func removeProfile(_ id: UUID) -> Bool {
        guard let index = options.profiles.firstIndex(where: { $0.id == id }) else { return false }
        options.profiles.remove(at: index)
        return true
    }
}

struct TerminalProfilePreferences: View {
    @ObservedObject var model: TerminalModule
    @State private var name = ""
    @State private var selection: UUID?
    @State private var pendingRemoval: TerminalProfile?
    @State private var invalidFolder = false

    private var profiles: [TerminalProfile] { model.options.profiles }
    private var selected: TerminalProfile? {
        profiles.first { $0.id == selection } ?? profiles.first { $0.matches(model.options) } ?? profiles.first
    }
    private var nameError: String? {
        TerminalProfile.nameError(name.trimmingCharacters(in: .whitespacesAndNewlines), in: profiles)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            PreferenceGroup("配置档案 · \(profiles.count)/\(TerminalProfile.limit)") {
                if profiles.count < TerminalProfile.limit {
                    PreferenceRow {
                        TextField("档案名称", text: $name)
                            .textFieldStyle(.roundedBorder)
                            .onSubmit(save)
                        Button("保存当前设置", action: save).disabled(nameError != nil)
                    }
                    if !profiles.isEmpty { Divider() }
                }
                if let profile = selected {
                    PreferenceRow {
                        VStack(alignment: .leading, spacing: 4) {
                            Picker("配置档案", selection: Binding(get: { profile.id }, set: { selection = $0 })) {
                                ForEach(profiles) { item in Text(item.name).tag(item.id) }
                            }
                            .labelsHidden()
                            let path = profile.folder.map { TerminalSession.abbreviate($0.path) } ?? "个人主目录"
                            Text("\(profile.theme.title) · \(profile.fontSize) pt · \(path)")
                                .font(.caption).foregroundStyle(.secondary)
                                .lineLimit(1).truncationMode(.middle).help(path)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        let matches = profile.matches(model.options)
                        Button(matches ? "已应用" : "应用") { invalidFolder = !model.applyProfile(profile.id) }
                            .disabled(matches)
                        Button(role: .destructive) { pendingRemoval = profile } label: {
                            Image(systemName: "trash")
                        }
                        .help("删除档案").accessibilityLabel("删除档案 \(profile.name)")
                    }
                }
            }
            .terminalFolderAlert(isPresented: $invalidFolder)
            if !name.isEmpty, let nameError {
                Text(nameError).font(.caption).foregroundStyle(.orange)
            } else {
                Text("目录仅用于新会话。配色和字号立即应用到所有标签。")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .alert(item: $pendingRemoval) { profile in
            Alert(title: Text("删除档案“\(profile.name)”？"),
                  message: Text("当前设置、目录和正在运行的会话都会保留。"),
                  primaryButton: .destructive(Text("删除")) {
                      model.removeProfile(profile.id)
                      selection = nil
                  },
                  secondaryButton: .cancel(Text("取消")))
        }
    }

    private func save() {
        guard nameError == nil else { return }
        guard model.saveProfile(named: name) else { invalidFolder = true; return }
        selection = profiles.last?.id
        name = ""
    }
}

struct TerminalProfileMenu: View {
    @ObservedObject var model: TerminalModule
    @State private var hover = false
    @State private var invalidFolder = false

    var body: some View {
        Menu {
            Button("选择启动目录…", action: model.choose)
            if !model.options.profiles.isEmpty {
                Section("应用档案 · 新会话目录与窗口外观") {
                    ForEach(model.options.profiles) { profile in
                        Button { invalidFolder = !model.applyProfile(profile.id) } label: {
                            if profile.matches(model.options) {
                                Label(profile.name, systemImage: "checkmark")
                            } else {
                                Text(profile.name)
                            }
                        }
                    }
                }
            }
        } label: {
            Image(systemName: "folder")
                .font(.system(size: 13, weight: .medium))
                .frame(width: 29, height: 28)
                .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .frame(width: 29, height: 28)
        .background(.primary.opacity(hover ? 0.1 : 0), in: RoundedRectangle(cornerRadius: 6))
        .onHover { hover = $0 }.animateChange(.feedback, for: hover)
        .help("启动目录与配置档案 · " + model.folderTitle)
        .accessibilityLabel("启动目录与配置档案")
        .terminalFolderAlert(isPresented: $invalidFolder)
    }
}

private extension View {
    func terminalFolderAlert(isPresented: Binding<Bool>) -> some View {
        alert("无法访问启动目录", isPresented: isPresented) {
            Button("好", role: .cancel) {}
        } message: {
            Text("请检查目录是否可用，或重新选择目录。当前设置保持不变。")
        }
    }
}
