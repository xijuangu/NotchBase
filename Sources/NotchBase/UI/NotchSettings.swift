import SwiftUI

struct NotchSettings: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var registry: ModuleRegistry

    var body: some View {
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
            Divider()
            PreferenceRow {
                delay("停留多久后唤起", selection: $settings.hoverDelay, values: AppSettings.hoverDelays)
                    .disabled(settings.hoverMode == .off)
            }
            Divider()
            PreferenceRow {
                delay("移开后收起展开面板", selection: $settings.hideDelay, values: AppSettings.hideDelays)
            }
        }
        Text("固定面板后，移开鼠标也会保持展开。收起面板即可取消固定。")
            .font(.callout).foregroundStyle(.secondary)
    }

    private func slot(_ title: String, selection: Binding<String?>) -> some View {
        Picker(title, selection: selection) {
            Text("自动").tag(String?.none)
            Text("默认提示").tag(Optional(""))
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
