import SwiftUI

struct LayoutSettings: View {
    @ObservedObject var registry: ModuleRegistry
    @ObservedObject var layout: PageLayout

    var body: some View {
        PreferenceGroup("模块 · \(registry.enabledModules.count) 个已启用") {
            if registry.modules.isEmpty {
                PreferenceRow {
                    Image(systemName: "square.stack.3d.up")
                        .font(.system(size: 20, weight: .medium)).foregroundStyle(.tint)
                        .frame(width: 32, height: 32)
                    VStack(alignment: .leading, spacing: 5) {
                        Text("接入第一个模块").fontWeight(.medium)
                        Text("模块随应用编译。用 Swift 编写卡片，底座负责布局、交互与动效。")
                            .font(.callout).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Link("查看模块开发指南 ↗", destination: URL(string: "https://github.com/xijuangu/NotchBase/blob/main/docs/MODULES.md")!)
                    }
                    Spacer(minLength: 0)
                }
            }
            ForEach(Array(registry.modules.enumerated()), id: \.element.id) { index, module in
                if index > 0 { Divider().padding(.leading, 56) }
                moduleRow(module, index: index)
            }
        }
        .animateChange(.layout, for: registry.modules.map(\.id))
        .animateChange(.layout, for: layout.pageCount > 1)
        PreferenceGroup("展开面板") {
            PreferenceRow {
                Text("页数")
                Spacer()
                Text("\(layout.pageCount) 页").monospacedDigit().foregroundStyle(.secondary)
                    .contentTransition(.opacity)
                    .animateChange(.feedback, for: layout.pageCount)
                Stepper("页数", value: Binding(get: { layout.pageCount }, set: { layout.setPageCount($0) }),
                        in: PageLayout.minPageCount...PageLayout.maxPageCount)
                    .labelsHidden()
            }
            Divider()
            PreferenceRow {
                PreferenceToggle("记住上次浏览的页面", isOn: $layout.rememberPage)
                    .disabled(layout.pageCount == 1)
            }
        }
        Text(registry.modules.isEmpty
             ? "先设置页面和唤起方式。接入模块后，即可在这里调整顺序、分配页面并配置每张卡片。"
             : "点调节按钮设置单个模块，用上下箭头调整顺序。展开后可轻扫或点圆点翻页。")
            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    private func moduleRow(_ module: any NotchModule, index: Int) -> some View {
        let enabled = registry.isEnabled(module)
        return PreferenceRow {
            Image(systemName: module.icon)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(.tint)
                .frame(width: 32, height: 32)
                .background(.tint.opacity(0.11), in: RoundedRectangle(cornerRadius: 9))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(module.title).fontWeight(.medium)
                if !module.summary.isEmpty {
                    Text(module.summary).font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if let configurable = module as? any ConfigurableModule {
                ModuleSettingsButton(module: configurable)
            }
            HStack(spacing: 1) {
                moveButton(module, offset: -1, disabled: index == 0)
                moveButton(module, offset: 1, disabled: index == registry.modules.count - 1)
            }
            if layout.pageCount > 1 {
                Picker("所在页", selection: Binding(
                    get: { layout.pageIndex(forModuleID: module.id) },
                    set: { layout.setPageIndex($0, forModuleID: module.id) })
                ) {
                    ForEach(0..<layout.pageCount, id: \.self) { i in Text("第 \(i + 1) 页").tag(i) }
                }
                .labelsHidden()
                .accessibilityLabel(module.title + "所在页")
                .frame(width: 82)
                .disabled(!enabled)
            }
            Toggle(module.title, isOn: Binding(get: { registry.isEnabled(module) },
                                              set: { registry.setEnabled($0, for: module) }))
                .labelsHidden()
                .accessibilityLabel(module.title)
        }
    }

    private func moveButton(_ module: any NotchModule, offset: Int, disabled: Bool) -> some View {
        let label = (offset < 0 ? "上移" : "下移") + module.title
        return Button { registry.move(module, by: offset) } label: {
            Image(systemName: offset < 0 ? "chevron.up" : "chevron.down")
                .font(.system(size: 11, weight: .semibold))
                .frame(width: 22, height: 26).contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .help(label).accessibilityLabel(label)
        .disabled(disabled)
    }
}
