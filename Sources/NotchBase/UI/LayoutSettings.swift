import SwiftUI

struct LayoutSettings: View {
    @ObservedObject var registry: ModuleRegistry
    @ObservedObject var layout: PageLayout
    let pinned: Bool
    let onPreviewPage: (Int) -> Void

    @State private var library = false
    @State private var pendingDisable: DisableRequest?

    private struct DisableRequest: Identifiable {
        let module: any NotchModule
        let detail: String
        var id: String { module.id }
    }

    private func change(_ module: any NotchModule, to enabled: Bool) {
        if !enabled, let warning = (module as? any ModuleWithTemporaryWork)?.disableWarning {
            pendingDisable = DisableRequest(module: module, detail: warning)
        } else {
            registry.setEnabled(enabled, for: module)
        }
    }
    private var available: [any NotchModule] {
        registry.modules.filter { !registry.enabledIDs.contains($0.id) }
    }

    var body: some View {
        if registry.modules.isEmpty {
            PreferenceGroup("模块") {
                PreferenceRow {
                    Text("注册第一张 SwiftUI 卡片后，可在这里配置它。")
                    Spacer()
                    Link("开发指南 ↗", destination: URL(string: "https://github.com/xijuangu/NotchBase/blob/main/docs/MODULES.md")!)
                }
            }
        } else {
            Picker("模块列表", selection: $library) {
                Text("已启用 · \(registry.enabledIDs.count)").tag(false)
                Text("可添加 · \(available.count)").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .alert(item: $pendingDisable) { request in
                Alert(title: Text("停用“\(request.module.title)”？"), message: Text(request.detail),
                      primaryButton: .destructive(Text("停用")) { registry.setEnabled(false, for: request.module) },
                      secondaryButton: .cancel(Text("取消")))
            }

            if library {
                moduleList(available, enabled: false)
                Text("启用后可在「已启用」中排序、分页和预览。连接日历或音乐需要你在卡片上单独确认。")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                moduleList(registry.enabledModules, enabled: true)
                pageControls
                Text(layout.pageCount > 1 ? "点上方页码可预览。轻扫面板或点击圆点也能翻页。" : "用上下箭头调整顺序，点调节按钮设置单个模块。增加页数后可为卡片指定页面。")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func moduleList(_ modules: [any NotchModule], enabled: Bool) -> some View {
        PreferenceGroup(enabled ? "面板顺序" : "可选模块") {
            if modules.isEmpty {
                PreferenceRow {
                    Text(enabled ? "面板还没有启用的模块" : "所有模块均已启用").foregroundStyle(.secondary)
                    Spacer()
                    Button(enabled ? "添加模块" : "查看已启用") { library.toggle() }
                }
            }
            ForEach(Array(modules.enumerated()), id: \.element.id) { index, module in
                if index > 0 { Divider().padding(.leading, 56) }
                moduleRow(module, index: index, count: modules.count, enabled: enabled)
            }
        }
        .animateChange(.layout, for: modules.map(\.id))
        .animateChange(.layout, for: layout.pageCount > 1)
    }

    private var pageControls: some View {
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

    private func moduleRow(_ module: any NotchModule, index: Int, count: Int, enabled: Bool) -> some View {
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
            if enabled {
                HStack(spacing: 1) {
                    moveButton(module, offset: -1, disabled: index == 0)
                    moveButton(module, offset: 1, disabled: index == count - 1)
                }
            }
            if enabled && layout.pageCount > 1 {
                Picker("所在页", selection: Binding(
                    get: { layout.pageIndex(forModuleID: module.id) },
                    set: { layout.setPageIndex($0, forModuleID: module.id) })
                ) {
                    ForEach(0..<layout.pageCount, id: \.self) { i in Text("第 \(i + 1) 页").tag(i) }
                }
                .labelsHidden()
                .accessibilityLabel(module.title + "所在页")
                .frame(width: 82)
                .help("选择模块所在页面")
            }
            if enabled {
                Toggle(module.title, isOn: Binding(get: { registry.isEnabled(module) },
                                                  set: { change(module, to: $0) }))
                    .labelsHidden()
                    .accessibilityLabel(module.title)
            } else {
                Button { registry.setEnabled(true, for: module) } label: {
                    Label("启用", systemImage: "plus")
                }.accessibilityLabel("启用" + module.title)
            }
        }
    }

    private func moveButton(_ module: any NotchModule, offset: Int, disabled: Bool) -> some View {
        let label = (offset < 0 ? "上移" : "下移") + module.title
        return Button { registry.move(module, by: offset, enabledOnly: true) } label: {
            Image(systemName: offset < 0 ? "chevron.up" : "chevron.down")
                .font(.system(size: 11, weight: .semibold))
                .frame(width: 22, height: 26).contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .help(label).accessibilityLabel(label)
        .disabled(disabled)
    }
}
