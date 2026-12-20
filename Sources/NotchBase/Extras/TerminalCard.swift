import SwiftUI

struct TerminalCard: View {
    @ObservedObject var model: TerminalModule
    @Environment(\.performModuleAction) private var perform

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if model.tabs.isEmpty {
                HStack(spacing: 11) {
                    Button(action: model.choose) {
                        Image(systemName: "folder.fill").font(.system(size: 16))
                            .foregroundStyle(.mint)
                            .frame(width: 33, height: 33)
                            .background(.mint.opacity(0.11), in: RoundedRectangle(cornerRadius: 9))
                    }
                    .buttonStyle(IslandPressStyle())
                    .accessibilityLabel("选择启动目录")
                    .help(model.launchProject == nil ? "选择新标签的启动目录" : "选择目录并改为单标签启动")
                    VStack(alignment: .leading, spacing: 3) {
                        Text(model.launchProject?.name ?? model.folderTitle).font(.system(size: 13, weight: .semibold))
                            .truncationMode(.middle)
                        Text(model.launchProject.map { "工作区 · \($0.tabs.count) 个标签" } ??
                             (model.options.dropsFromTop ? "zsh · 下拉窗口" : "本地 zsh")).font(.caption).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity, alignment: .leading).lineLimit(1)
                    Button { _ = perform("alternate") } label: {
                        Image(systemName: model.options.dropsFromTop ? "macwindow" : "rectangle.topthird.inset.filled")
                            .font(.system(size: 13)).foregroundStyle(.secondary)
                            .frame(width: 24, height: 28).contentShape(Rectangle())
                    }
                    .buttonStyle(IslandPressStyle())
                    .help(model.options.dropsFromTop ? "用独立窗口打开" : "从刘海下拉")
                    .accessibilityLabel(model.options.dropsFromTop ? "用独立窗口打开" : "从刘海下拉")
                    if !model.options.projects.isEmpty {
                        Menu {
                            ForEach(model.options.projects) { project in
                                Button(project.name) { _ = perform(project.actionID) }
                            }
                            if model.launchProject != nil {
                                Divider()
                                Button("单独打开 · " + model.folderTitle) { _ = perform("single") }
                                Button("取消启动工作区") { model.options.launchProject = nil }
                            }
                        } label: {
                            Image(systemName: "square.stack.3d.up").frame(width: 24, height: 28)
                        }
                        .menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width: 24)
                        .help("打开已保存的工作区").accessibilityLabel("打开已保存的工作区")
                    }
                    NotchButton(title: "打开终端") { _ = perform("open") }
                }
                .padding(.vertical, 3)
            } else {
                ForEach(Array(model.tabs.enumerated()), id: \.element.id) { index, tab in
                    let selected = model.selection == tab.id
                    Button { _ = perform(model.tabs.count == 1 ? "open" : tab.id.uuidString) } label: {
                        HStack(spacing: 10) {
                            Image(systemName: tab.isLive ? "chevron.right" : "stop.circle")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(selected ? Color.mint : Color.white.opacity(0.65))
                            Text(tab.displayName)
                                .font(.system(size: 12, weight: .medium, design: .monospaced))
                                .lineLimit(1).truncationMode(.middle)
                            Spacer(minLength: 2)
                            if tab.isLive && (tab.isBusy || tab.result != nil || tab.alertOnce) {
                                TerminalCommandStatus(tab: tab, accent: .mint, detail: .white.opacity(0.75))
                            } else {
                                Text(tab.isLive ? (tab.hasOutput ? "有新输出" : "继续") : "已退出")
                                    .font(.caption).foregroundStyle(tab.hasOutput ? Color.mint : Color.white.opacity(0.65))
                            }
                            Image(systemName: "arrow.up.forward").font(.caption)
                        }
                        .padding(.horizontal, 10).frame(height: 34)
                        .background(selected ? Color.mint.opacity(0.09) : Color.white.opacity(0.045),
                                    in: RoundedRectangle(cornerRadius: 8))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(IslandPressStyle())
                    .contextMenu {
                        if !model.workspaceOpen {
                            Button(model.options.dropsFromTop ? "用独立窗口打开" : "从刘海下拉") {
                                model.select(tab)
                                _ = perform("alternate")
                            }
                        }
                    }
                    .help("打开标签 \(index + 1) · \(tab.displayName)")
                }
            }
            if let problem = model.problem { Text(problem).foregroundStyle(.orange).font(.caption) }
        }
        .animateChange(.layout, for: model.tabs.count)
    }
}

struct TerminalPreferences: View {
    @ObservedObject var model: TerminalModule
    private enum Section { case general, profiles, interaction, projects }
    @State private var section = Section.general

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Picker("终端设置", selection: $section) {
                Text("常规").tag(Section.general)
                Text("配置档案").tag(Section.profiles)
                Text("工作区").tag(Section.projects)
                Text("导航与文件").tag(Section.interaction)
            }
            .labelsHidden().pickerStyle(.segmented)
            if section == .projects {
                TerminalProjectPreferences(model: model)
            } else if section == .interaction {
                TerminalInteractionPreferences(model: model)
            } else if section == .profiles {
                PreferenceGroup("当前设置") {
                    PreferenceRow {
                        Image(systemName: "folder").foregroundStyle(.tint)
                        Text(TerminalSession.abbreviate(model.folder.path))
                            .lineLimit(1).truncationMode(.middle).help(model.folder.path)
                        Spacer()
                        Text("\(model.options.theme.title) · \(model.options.fontSize) pt")
                            .font(.callout).foregroundStyle(.secondary).fixedSize()
                    }
                }
                TerminalProfilePreferences(model: model)
                Text("在「常规」调整启动目录与外观后，回来保存为档案。终端窗口的文件夹菜单可直接应用档案。恢复默认设置会保留档案。")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                general
            }
        }
    }

    @ViewBuilder private var general: some View {
        PreferenceGroup("启动目录与外观") {
            PreferenceRow {
                Text(TerminalSession.abbreviate(model.folder.path)).lineLimit(1).truncationMode(.middle).help(model.folder.path)
                Spacer()
                Button("选择目录…", action: model.choose)
            }
            Divider()
            PreferenceRow {
                Text("配色")
                Spacer()
                Picker("配色", selection: $model.options.theme) {
                    ForEach(TerminalTheme.allCases, id: \.self) { theme in
                        Text(theme.title).tag(theme)
                    }
                }.labelsHidden().pickerStyle(.segmented).fixedSize()
            }
            Divider()
            PreferenceRow {
                Text("字号")
                Spacer()
                Stepper("\(model.options.fontSize) pt", value: $model.options.fontSize, in: 11...19)
                    .monospacedDigit()
            }
        }
        PreferenceGroup("窗口与提醒") {
            PreferenceRow { PreferenceToggle("从刘海下拉，切换应用时收起", isOn: $model.options.dropsFromTop) }
            Divider()
            PreferenceRow { PreferenceToggle("离开终端后，耗时满 5 秒的命令完成时提醒", isOn: $model.options.alertLongCommands) }
        }
        Text("窗口样式在下次开窗时生效。⌘W 关窗保留会话。本机 zsh 跳过个人启动脚本。停用模块或退出应用将结束会话。")
            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}
