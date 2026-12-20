import SwiftUI

struct TerminalProjectBrowser: View {
    @ObservedObject var model: TerminalModule
    @State private var selection: UUID?
    @State private var draft = ""
    @State private var feedback: String?
    @State private var confirm: Confirmation?
    private struct Confirmation: Identifiable {
        let operation: Operation
        let project: TerminalProject
        var id: UUID { project.id }
    }
    private var palette: TerminalPalette { model.options.theme.palette }
    private var list: [TerminalProject] { model.options.projects }
    private var current: TerminalProject? {
        list.first { $0.id == selection } ?? model.launchProject ?? list.first
    }
    private enum Operation: String {
        case replace = "用当前布局更新"
        case remove = "删除工作区"
        case restore = "切换工作区"
        var detail: String {
            switch self {
            case .replace: "将覆盖保存的目录、标签、分屏和配色。正在运行的会话保持不变。"
            case .remove: "只移除已保存的布局。文件和当前会话都会保留。"
            case .restore: "新标签就绪后将结束当前全部会话，未提交的输入和后台作业可能丢失。不会重放历史命令。"
            }
        }
    }

    var body: some View {
        GeometryReader { geometry in
            browser(compact: geometry.size.height < 340, width: geometry.size.width)
        }
    }

    private func browser(compact: Bool, width: CGFloat) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 9) {
                    Text("已保存   \(list.count) / \(TerminalProject.limit)")
                        .font(.system(size: 11, weight: .medium)).foregroundStyle(palette.muted)
                        .padding(.leading, 9)
                    ScrollView {
                        VStack(spacing: 3) {
                            ForEach(list) { item in
                                let selected = current?.id == item.id
                                Button { selection = item.id; feedback = nil } label: {
                                    HStack(spacing: 6) {
                                        if width > 690 || item.id != model.options.launchProject {
                                            Image(systemName: item.layoutIcon).frame(width: 16)
                                        }
                                        Text(item.name).lineLimit(1).truncationMode(.middle)
                                        Spacer(minLength: 0)
                                        if item.id == model.options.launchProject {
                                            Image(systemName: "star.fill").font(.system(size: 10)).help("启动工作区")
                                        }
                                    }
                                    .font(.system(size: 12, weight: selected ? .semibold : .regular))
                                    .foregroundStyle(selected ? palette.tint : palette.text)
                                    .padding(.horizontal, 8).frame(height: 33)
                                    .background(palette.tint.opacity(selected ? 0.11 : 0), in: RoundedRectangle(cornerRadius: 7))
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain).help(item.name)
                                .accessibilityAddTraits(selected ? .isSelected : [])
                            }
                        }
                    }
                }.padding(.horizontal, 8).padding(.top, 16).frame(width: min(236, max(176, width * 0.26))).background(palette.bar.opacity(0.55))
                Divider()
                if let item = current {
                    details(item, compact: compact)
                } else {
                    VStack(spacing: 11) {
                        Image(systemName: "square.stack.3d.up").font(.system(size: 24)).foregroundStyle(palette.tint)
                        Text("保存这一组标签").font(.headline)
                        Text("记住目录、标签名、分屏和外观。\n下次打开时启动新的 zsh，不重跑命令。")
                            .font(.system(size: 12)).foregroundStyle(palette.muted).multilineTextAlignment(.center)
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            Divider()
            HStack(spacing: 10) {
                TextField("新工作区名称", text: $draft)
                    .textFieldStyle(.plain).font(.system(size: 12))
                    .padding(.horizontal, 10).frame(maxWidth: 185).frame(height: 27)
                    .background(palette.muted.opacity(0.1), in: RoundedRectangle(cornerRadius: 6))
                    .onSubmit { if !draft.isEmpty { save() } }
                Button("保存当前布局") { save() }
                    .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || list.count >= TerminalProject.limit)
                Spacer(minLength: 0)
                Text(feedback ?? model.problem ?? (list.count >= TerminalProject.limit ? "工作区已满" : "仅保存布局，不保存命令"))
                    .lineLimit(2).font(.system(size: 11))
                    .foregroundStyle(feedback == nil && model.problem == nil ? palette.muted : palette.tint)
            }
            .controlSize(.small).padding(.horizontal, 14).frame(height: 48).background(palette.bar)
        }
        .disabled(model.restoring != nil)
        .overlay {
            if model.restoring != nil { ProgressView().controlSize(.small) }
        }
        .background(palette.background)
        .alert(item: $confirm) { request in
            let action = request.operation
            let project = request.project
            return Alert(title: Text("\(action.rawValue)“\(project.name)”？"),
                  message: Text(action.detail),
                  primaryButton: .destructive(Text(action.rawValue)) {
                      guard model.options.projects.contains(project) else {
                          feedback = "工作区已更改，请重新选择"
                          return
                      }
                      switch action {
                      case .replace: save(replacing: project)
                      case .remove:
                          model.removeProject(project.id)
                          selection = nil
                          feedback = "已删除保存的布局"
                      case .restore:
                          feedback = nil
                          model.restore(project.id, confirmed: true)
                      }
                  },
                  secondaryButton: .cancel(Text("取消")))
        }
        .onExitCommand { model.show(nil) }
    }

    private func save(replacing project: TerminalProject? = nil) {
        do {
            let saved = try model.saveProject(named: project?.name ?? draft, replacing: project?.id)
            if project == nil { draft = "" }
            selection = saved.id
            feedback = project == nil ? "已保存工作区" : "已更新布局"
        } catch { feedback = error.localizedDescription }
    }

    private func details(_ item: TerminalProject, compact: Bool) -> some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: compact ? 7 : 13) {
                    HStack {
                        Text(item.name).font(.system(size: 17, weight: .semibold))
                            .lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 4)
                        let pinned = item.id == model.options.launchProject
                        Button {
                            selection = item.id
                            model.options.launchProject = pinned ? nil : item.id
                            feedback = pinned ? "已恢复普通启动" : "无会话时将打开此工作区"
                        } label: {
                            Label(pinned ? "启动工作区" : "设为启动", systemImage: pinned ? "star.fill" : "star")
                                .font(.system(size: 11, weight: .medium)).fixedSize()
                                .foregroundStyle(pinned ? palette.tint : palette.muted)
                        }.buttonStyle(.plain)
                    }
                    Text("\(item.tabs.count) 个标签   ·   \(item.layoutName)   ·   \(item.theme.title)   ·   \(item.fontSize) pt")
                        .foregroundStyle(palette.muted).font(.system(size: 11))
                    if !compact { projectPreview(item) }
                    VStack(spacing: 8) {
                        ForEach(item.tabs.indices, id: \.self) { index in
                            let tab = item.tabs[index]
                            HStack(spacing: 9) {
                                Text("\(index + 1)").font(.system(size: 10, weight: .medium, design: .monospaced))
                                    .frame(width: 18, height: 18).background(palette.muted.opacity(0.12), in: RoundedRectangle(cornerRadius: 5))
                                Text(tab.title).font(.system(size: 12, weight: .medium)).frame(maxWidth: 110, alignment: .leading)
                                Text(TerminalSession.abbreviate(tab.folder.path)).foregroundStyle(palette.muted)
                                    .font(.system(size: 11)).truncationMode(.middle).help(tab.folder.path)
                                Spacer(minLength: 0)
                            }
                            .lineLimit(1).foregroundStyle(item.selection == index ? palette.tint : palette.text).privacySensitive()
                        }
                    }
                }.padding(.horizontal, 19).padding(.vertical, compact ? 8 : 16)
            }
            HStack(spacing: 14) {
                Button { confirm = Confirmation(operation: .remove, project: item) } label: { Image(systemName: "trash") }
                    .accessibilityLabel("删除工作区").help("删除工作区").buttonStyle(.plain)
                Button("更新布局") { confirm = Confirmation(operation: .replace, project: item) }.buttonStyle(.plain)
                Spacer()
                Button { confirm = Confirmation(operation: .restore, project: item) } label: {
                    Text(model.switchBlocked ? "终端忙碌中" : "切换工作区…")
                        .padding(.horizontal, 12).frame(height: 27)
                        .foregroundStyle(palette.bar)
                        .background(palette.tint, in: RoundedRectangle(cornerRadius: 7))
                }
                .buttonStyle(.plain).disabled(model.switchBlocked).opacity(model.switchBlocked ? 0.5 : 1)
            }.font(.system(size: 12, weight: .medium)).padding(.horizontal, 19).frame(height: 44)
        }
    }

    private func projectPreview(_ item: TerminalProject) -> some View {
        GeometryReader { proxy in
            if let pair = item.pair {
                let columns = pair.columns
                let stack = columns ? AnyLayout(HStackLayout(spacing: 4)) : AnyLayout(VStackLayout(spacing: 4))
                stack {
                    miniPane(item, pair.first)
                        .frame(width: columns ? (proxy.size.width - 4) * pair.fraction : nil,
                               height: columns ? nil : (proxy.size.height - 4) * pair.fraction)
                    miniPane(item, pair.second)
                }
            } else {
                miniPane(item, item.selection)
            }
        }
        .frame(height: 98).padding(5).background(palette.bar, in: RoundedRectangle(cornerRadius: 10))
        .accessibilityHidden(true)
    }

    private func miniPane(_ item: TerminalProject, _ index: Int) -> some View {
        let colors = item.theme.palette
        let active = item.selection == index
        return HStack(spacing: 6) {
            Image(systemName: "chevron.right").foregroundStyle(colors.tint)
            Text(item.tabs[index].title).lineLimit(1).truncationMode(.middle).foregroundStyle(colors.text)
        }
        .font(.system(size: 11, weight: .medium, design: .monospaced))
        .padding(.horizontal, 6).frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(colors.background, in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(active ? colors.tint : colors.muted.opacity(0.25)))
        .clipped()
    }
}

struct TerminalProjectPreferences: View {
    @ObservedObject var model: TerminalModule

    var body: some View {
        PreferenceGroup("启动工作区") {
            PreferenceRow {
                Picker("没有会话时", selection: $model.options.launchProject) {
                    Text("打开单个标签").tag(UUID?.none)
                    ForEach(model.options.projects) { item in Text(item.name).tag(Optional(item.id)) }
                }
            }
        }
        Text("在终端按 ⇧⌘P 保存或管理最多 8 个工作区。保存当前目录、标签名、分屏与外观，恢复时重新启动 zsh，不执行历史命令。")
            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        Text("只有主动打开终端且没有现存会话时，才加载启动工作区。恢复默认设置会保留已保存的工作区。")
            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}
