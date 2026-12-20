import SwiftUI

/// 兼容旧版档案。新布局统一保存为工作区。
struct TerminalProfile: Identifiable, Equatable, Codable {
    static let limit = 6
    static let nameLimit = 20

    var id = UUID()
    var name: String
    let folder: URL?
    let theme: TerminalTheme
    let fontSize: Int

    /// 恢复偏好只检查数据本身，不探测外接盘等暂时不可用的目录。
    static func validated(_ profiles: [Self]) -> [Self] {
        var result: [Self] = []
        for var profile in profiles {
            if result.count == limit { break }
            profile.name = profile.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard (1...nameLimit).contains(profile.name.count),
                  profile.name.rangeOfCharacter(from: CharacterSet.controlCharacters.union(.newlines)) == nil,
                  !result.contains(where: {
                      $0.id == profile.id || $0.name.compare(profile.name, options: [.caseInsensitive, .widthInsensitive]) == .orderedSame
                  }),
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
    @State private var selection: UUID?
    @State private var pendingRemoval: TerminalProfile?
    @State private var invalidFolder = false

    private var profiles: [TerminalProfile] { model.options.profiles }
    private var selected: TerminalProfile? {
        profiles.first { $0.id == selection } ?? profiles.first { $0.matches(model.options) } ?? profiles.first
    }

    var body: some View {
        DisclosureGroup("旧版配置档案") {
            if let profile = selected {
                HStack {
                    Picker("档案", selection: Binding(get: { profile.id }, set: { selection = $0 })) {
                        ForEach(profiles) { item in Text(item.name).tag(item.id) }
                    }
                    .labelsHidden()
                    let matches = profile.matches(model.options)
                    Button(matches ? "已应用" : "应用") { invalidFolder = !model.applyProfile(profile.id) }
                        .disabled(matches).help("配色和字号立即生效，目录仅用于新会话")
                    Button(role: .destructive) { pendingRemoval = profile } label: {
                        Image(systemName: "trash")
                    }
                    .help("删除档案").accessibilityLabel("删除档案 \(profile.name)")
                }
                let path = profile.folder.map { TerminalSession.abbreviate($0.path) } ?? "个人主目录"
                Text("\(profile.theme.title) · \(profile.fontSize) pt · \(path)")
                    .font(.caption).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle).help(path)
            }
        }
        .alert("无法访问启动目录", isPresented: $invalidFolder) {
            Button("好", role: .cancel) {}
        } message: {
            Text("请检查目录是否可用。当前设置保持不变。")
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
}
