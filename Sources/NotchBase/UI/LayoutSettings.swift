import SwiftUI

struct LayoutSettings: View {
    @ObservedObject var registry: ModuleRegistry
    @ObservedObject var layout: PageLayout
    let pinned: Bool
    let onPreviewPage: (Int) -> Void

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
            if layout.pageCount > 1 {
                pageOverview
                    .padding(.horizontal, 14)
                    .padding(.bottom, 12)
            }
            Divider()
            PreferenceRow {
                PreferenceToggle("记住上次浏览的页面", isOn: $layout.rememberPage)
                    .disabled(layout.pageCount == 1)
            }
        }
        Text(registry.modules.isEmpty
             ? "先设置页面和唤起方式。接入模块后，即可在这里调整顺序、分配页面并配置每张卡片。"
             : (layout.pageCount > 1 ? "点上方页码预览对应页面。轻扫面板或点击圆点也能翻页。" : "点调节按钮设置单个模块，用上下箭头调整顺序。增加页数后，可为卡片指定页面。"))
            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    private var pageOverview: some View {
        HStack(spacing: 6) {
            ForEach(0..<layout.pageCount, id: \.self) { index in
                let cards = registry.enabledModules.filter { layout.pageIndex(forModuleID: $0.id) == index }
                let selected = pinned && layout.currentPage == index
                let names = cards.isEmpty ? "空白页" : cards.map(\.title).joined(separator: "、")
                Button { onPreviewPage(index) } label: {
                    VStack(spacing: 6) {
                        Text("第 \(index + 1) 页").font(.caption.weight(.medium))
                        HStack(spacing: 3) {
                            ForEach(cards.prefix(2), id: \.id) { card in
                                Image(systemName: card.icon)
                            }
                            if cards.count > 2 { Text("+\(cards.count - 2)").monospacedDigit() }
                            if cards.isEmpty { Image(systemName: "minus").foregroundStyle(.tertiary) }
                        }
                        .font(.system(size: 10)).frame(height: 13)
                    }
                    .frame(maxWidth: .infinity, minHeight: 51)
                    .foregroundStyle(selected ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                    .background(RoundedRectangle(cornerRadius: 9).fill(
                        selected ? AnyShapeStyle(.tint.opacity(0.14)) : AnyShapeStyle(.primary.opacity(0.045))))
                    .contentShape(Rectangle())
                }
                .buttonStyle(IslandPressStyle())
                .accessibilityLabel("预览第 \(index + 1) 页")
                .accessibilityValue(names)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .help("预览第 \(index + 1) 页 · \(names)")
            }
        }
        .animateChange(.feedback, for: layout.currentPage)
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
