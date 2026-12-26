import SwiftUI
#if canImport(NotchBaseSDK)
import NotchBaseSDK
#endif

extension AppSettings {
    func noticeSelection(for id: String) -> Binding<Bool> {
        Binding(get: { self.allowsNotices(from: id) }, set: { self.setNotices($0, for: id) })
    }
}

struct NotchSettings: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var registry: ModuleRegistry

    @State private var displays: [DisplayInfo] = []
    @State private var choosingNotices = false
    private var sources: [any NotchModule] { registry.modules.filter(\.supportsCompactNotices) }

    var body: some View {
        displayPreference
            .onAppear { refreshDisplays() }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
                refreshDisplays()
            }
            .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)) { _ in
                refreshDisplays()
            }

        PreferenceGroup("紧凑提示") {
            ZStack(alignment: .top) {
                LinearGradient(colors: [Color(red: 0.12, green: 0.27, blue: 0.37), .teal.opacity(0.6), .mint.opacity(0.48)],
                               startPoint: .bottomLeading, endPoint: .topTrailing)
                HStack(spacing: 0) {
                    CompactSlotView(registry: registry, settings: settings, side: .leading)
                    Color.black.frame(width: 158, height: 32)
                    CompactSlotView(registry: registry, settings: settings, side: .trailing)
                }
                .padding(.horizontal, 9)
                .background(Color.black, in: UnevenRoundedRectangle(bottomLeadingRadius: 13, bottomTrailingRadius: 13))
            }
            .frame(height: 61)
            .clipShape(UnevenRoundedRectangle(topLeadingRadius: 13, topTrailingRadius: 13))
            .accessibilityHidden(true)
            PreferenceRow {
                slot("左侧", selection: $settings.leading)
                Spacer(minLength: 8)
                slot("右侧", selection: $settings.trailing)
            }
            Divider()
            PreferenceRow {
                PreferenceToggle("始终显示紧凑提示", isOn: $settings.alwaysShowCompact)
            }
        }
        Text("点击紧凑提示中的图标可直接查看对应模块。")
            .font(.callout).foregroundStyle(.secondary)

        PreferenceGroup("提醒") {
            PreferenceRow {
                PreferenceToggle("紧凑通知", isOn: $settings.compactNotices)
            }
            Divider()
            PreferenceRow {
                PreferenceToggle("结果提示音", isOn: $settings.noticeSound)
                    .disabled(!settings.compactNotices)
            }
            Divider()
            PreferenceRow {
                Button { choosingNotices = true } label: {
                    HStack {
                        Text("允许提醒的模块")
                        Spacer()
                        let count = sources.filter { settings.allowsNotices(from: $0.id) }.count
                        Text("\(count) 个模块").foregroundStyle(.secondary)
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .sheet(isPresented: $choosingNotices) { noticeSettings }
            }
        }
        Text("点击提醒可打开对应卡片。点面板上的铃铛可回看本次使用期间最近 50 条结果。")
            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)

        PreferenceGroup("鼠标行为") {
            PreferenceRow {
                if settings.alwaysShowCompact {
                    PreferenceToggle("悬停时展开面板", isOn: Binding(
                        get: { settings.hoverMode == .expand },
                        set: { settings.hoverMode = $0 ? .expand : .peek }
                    ))
                } else {
                    Text("鼠标移到屏幕顶部中央时")
                    Spacer()
                    Picker("鼠标移到屏幕顶部中央时", selection: $settings.hoverMode) {
                        ForEach(HoverMode.allCases) { mode in Text(mode.title).tag(mode) }
                    }
                    .labelsHidden()
                }
            }
            if settings.hoverMode == .expand || (!settings.alwaysShowCompact && settings.hoverMode == .peek) {
                Divider()
                PreferenceRow { delay("悬停延迟", selection: $settings.hoverDelay, values: AppSettings.hoverDelays) }
            }
            Divider()
            PreferenceRow {
                delay("收起延迟", selection: $settings.hideDelay, values: AppSettings.hideDelays)
            }
        }
        Text("点击图钉可固定面板。再次点击图钉或收起面板即可取消固定。")
            .font(.callout).foregroundStyle(.secondary)
    }

    private func refreshDisplays() {
        displays = NSScreen.screens.map { DisplayInfo($0) }
    }

    private var noticeSettings: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("允许提醒的模块").font(.system(size: 17, weight: .semibold))
                Spacer()
                Button("完成") { choosingNotices = false }.keyboardShortcut(.defaultAction)
            }
            if sources.isEmpty {
                Text("安装支持紧凑通知的模块后，可在这里选择。").foregroundStyle(.secondary)
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        let first = sources.first?.id
                        ForEach(sources, id: \.id) { module in
                            if module.id != first { Divider() }
                            PreferenceRow {
                                Text(verbatim: module.title).lineLimit(2).help(module.title)
                                    .accessibilityHidden(true)
                                Spacer()
                                if !registry.isEnabled(module) {
                                    Text("已停用").font(.caption).foregroundStyle(.secondary).fixedSize()
                                }
                                Toggle(module.title, isOn: settings.noticeSelection(for: module.id)).labelsHidden()
                            }
                        }
                    }
                    .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 13))
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(maxHeight: 320).fixedSize(horizontal: false, vertical: true)
            }
            Text(settings.compactNotices ? "关闭提醒后，仍可在卡片中查看进展。" : "紧凑通知已关闭。再次开启时会沿用这里的选择。")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(22).frame(width: 398)
        .toggleStyle(.switch)
        .onExitCommand { choosingNotices = false }
    }

    private var displayPreference: some View {
        PreferenceGroup("位置与宽度") {
            PreferenceRow {
                Label("面板位置", systemImage: "display")
                Spacer()
                Picker("面板位置", selection: $settings.display) {
                    Text("自动").tag(DisplayPreference.automatic)
                    Text("跟随鼠标").tag(DisplayPreference.followPointer)
                    Divider()
                    ForEach(displays.indices, id: \.self) { index in
                        if let id = displays[index].id, displays.firstIndex(where: { $0.id == id }) == index {
                            Text("固定到 \(displays[index].name) · \(index + 1)")
                                .tag(DisplayPreference.fixed(id))
                        }
                    }
                    if case .fixed(let id) = settings.display, !displays.contains(where: { $0.id == id }) {
                        Text("固定的显示器已断开").tag(settings.display).disabled(true)
                    }
                }
                .labelsHidden()
                .lineLimit(1)
                .frame(maxWidth: 255, alignment: .trailing)
            }
            Divider()
            PreferenceRow {
                Text(displayDescription)
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            Divider()
            PreferenceRow {
                Text("面板宽度上限")
                Spacer()
                Picker("面板宽度上限", selection: $settings.panelWidth) {
                    ForEach(PanelWidth.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .labelsHidden().pickerStyle(.segmented).frame(width: 210)
            }
        }
    }

    private var displayDescription: String {
        switch settings.display {
        case .automatic:
            "优先选择带刘海的屏幕。没有刘海时，面板显示在主屏顶部中央。"
        case .followPointer:
            "从任意屏幕顶部中央打开面板。固定后，面板会留在当前屏幕。"
        case .fixed(let id):
            displays.contains { $0.id == id }
                ? "所选屏幕断开时自动切换，重新连接后切回。"
                : "暂时使用自动模式，重新连接后会回到选定的屏幕。"
        }
    }

    private func slot(_ title: String, selection: Binding<String?>) -> some View {
        Picker(title, selection: selection) {
            Text("自动").tag(String?.none)
            Text("默认提示").tag(Optional(""))
            if let id = selection.wrappedValue, !id.isEmpty,
               !registry.modules.contains(where: { $0.id == id }) {
                let removed = registry.removedBundles.first { $0.id == id }
                Text(removed.map { $0.title + "（已移除）" } ?? "模块暂不可用").tag(Optional(id)).disabled(true)
            }
            ForEach(registry.modules, id: \.id) { module in
                Text(module.title + (registry.isEnabled(module) ? "" : "（已停用）"))
                    .tag(Optional(module.id))
                    .disabled(!registry.isEnabled(module))
            }
        }
        .frame(maxWidth: 205)
    }

    private func delay(_ title: String, selection: Binding<Int>, values: [Int]) -> some View {
        HStack {
            Text(title)
            Spacer(minLength: 12)
            Picker(title, selection: selection) {
                ForEach(values, id: \.self) { value in
                    Text(value == 0 ? "立即" : "\(Double(value) / 1000, specifier: "%g") 秒").tag(value)
                }
            }
            .labelsHidden()
            .frame(width: 112)
        }
    }
}
