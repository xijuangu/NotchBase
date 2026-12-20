import SwiftUI

struct NotchSettings: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var registry: ModuleRegistry

    @State private var displays: [DisplayInfo] = []

    var body: some View {
        displayPreference
            .onAppear { refreshDisplays() }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
                refreshDisplays()
            }
            .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)) { _ in
                refreshDisplays()
            }

        PreferenceGroup("紧凑指示") {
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
        }

        PreferenceGroup("鼠标行为") {
            PreferenceRow {
                Text("移到刘海时")
                Spacer()
                Picker("移到刘海时", selection: $settings.hoverMode) {
                    ForEach(HoverMode.allCases) { mode in Text(mode.title).tag(mode) }
                }
                .labelsHidden()
            }
            if settings.hoverMode != .off {
                Divider()
                PreferenceRow { delay("悬停后唤起", selection: $settings.hoverDelay, values: AppSettings.hoverDelays) }
            }
            Divider()
            PreferenceRow {
                delay("移开后收起", selection: $settings.hideDelay, values: AppSettings.hideDelays)
            }
        }
        Text("固定面板后，移开鼠标也会保持展开。收起面板即可取消固定。")
            .font(.callout).foregroundStyle(.secondary)
    }

    private func refreshDisplays() {
        displays = NSScreen.screens.map { DisplayInfo($0) }
    }

    private var displayPreference: some View {
        PreferenceGroup("显示器") {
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
        }
    }

    private var displayDescription: String {
        switch settings.display {
        case .automatic:
            "优先使用带刘海的屏幕。没有刘海时，从主屏顶部中央唤起。"
        case .followPointer:
            "在任意屏幕的顶部中央唤起。固定面板后，它会留在当前屏幕。"
        case .fixed(let id):
            displays.contains { $0.id == id }
                ? "只在选定的屏幕上唤起。断开时临时切换为自动。"
                : "当前使用自动选屏，重新连接后会恢复原来的选择。"
        }
    }

    private func slot(_ title: String, selection: Binding<String?>) -> some View {
        Picker(title, selection: selection) {
            Text("自动").tag(String?.none)
            Text("默认提示").tag(Optional(""))
            if let id = selection.wrappedValue, !id.isEmpty,
               !registry.modules.contains(where: { $0.id == id }) {
                let removed = registry.removedBundles.first { $0.id == id }
                Text(removed.map { $0.title + "（已移除）" } ?? "当前构建未载入").tag(Optional(id)).disabled(true)
            }
            ForEach(registry.modules, id: \.id) { module in
                if CompactContent.view(module, side: .leading, allowOpposite: true) != nil {
                    Text(module.title + (registry.isEnabled(module) ? "" : "（已关闭）"))
                        .tag(Optional(module.id))
                        .disabled(!registry.isEnabled(module))
                }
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
