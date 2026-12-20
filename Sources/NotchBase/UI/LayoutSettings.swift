import SwiftUI

struct LayoutSettings: View {
    @ObservedObject var registry: ModuleRegistry
    @ObservedObject var layout: PageLayout
    let pinned: Bool
    let onPreviewPage: (Int) -> Void
    @State private var pending: Confirmation?

    private struct Confirmation: Identifiable {
        let id = UUID()
        let title: String
        let detail: String
        let action: String
        let perform: @MainActor () -> Void
    }

    private var inactive: [any NotchModule] {
        registry.modules.filter { !registry.enabledIDs.contains($0.id) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack(spacing: 14) {
                Text("已启用 · \(registry.enabledIDs.count)")
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                if !registry.removedBundles.isEmpty {
                    Menu {
                        Section("重新添加并启用") {
                            ForEach(registry.removedBundles) { item in
                                Button(item.title) { registry.restore(item.id) }
                            }
                        }
                    } label: {
                        Label("已移除 · \(registry.removedBundles.count)", systemImage: "arrow.counterclockwise")
                    }.fixedSize().help("重新添加内置模块，并恢复原有设置")
                }
                if !registry.enabledIDs.isEmpty || layout.pageCount > 1 { pages }
            }
            if layout.pageCount > 1 { overview }
            if registry.enabledIDs.isEmpty {
                empty
            } else {
                moduleList(registry.enabledModules, enabled: true)
            }
            if !inactive.isEmpty {
                Text("未启用 · \(inactive.count)").font(.system(size: 13, weight: .semibold))
                    .padding(.top, 5)
                moduleList(inactive, enabled: false)
            }
        }
        .animateChange(.layout, for: registry.enabledIDs)
        .alert(item: $pending) { item in
            Alert(title: Text(item.title), message: Text(item.detail),
                  primaryButton: .destructive(Text(item.action)) { item.perform() },
                  secondaryButton: .cancel(Text("取消")))
        }
    }

    private var empty: some View {
        VStack(spacing: 8) {
            Image(systemName: "square.dashed").font(.title).foregroundStyle(.secondary)
            if !inactive.isEmpty {
                Text("从下方启用第一张卡片").fontWeight(.medium)
            } else if !registry.removedBundles.isEmpty {
                Text("在「已移除」中重新添加卡片").fontWeight(.medium)
            } else {
                Link("接入第一张 SwiftUI 卡片 ↗", destination: URL(string: "https://github.com/xijuangu/NotchBase/blob/main/docs/MODULES.md")!)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 100)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 12))
    }

    private var pages: some View {
        Menu {
            Picker("页数", selection: Binding(get: { layout.pageCount }, set: { setPageCount($0) })) {
                ForEach(1...PageLayout.maxPageCount, id: \.self) { Text("\($0) 页").tag($0) }
            }.pickerStyle(.inline)
            if layout.pageCount > 1 {
                Divider()
                Toggle("记住上次浏览的页面", isOn: $layout.rememberPage)
            }
        } label: {
            Label("\(layout.pageCount) 页", systemImage: "rectangle.stack")
        }
        .fixedSize().accessibilityLabel("设置面板页数，当前 \(layout.pageCount) 页")
        .help("调整页数和翻页偏好")
    }

    private func setPageCount(_ count: Int) {
        guard count < layout.pageCount else { layout.setPageCount(count); return }
        pending = Confirmation(title: "将面板减少为 \(count) 页？",
                               detail: "后续页面的卡片将合并到第 \(count) 页。增加页数时需要重新分配。",
                               action: "减少页数") { layout.setPageCount(count) }
    }

    private var overview: some View {
        HStack(spacing: 6) {
            ForEach(0..<layout.pageCount, id: \.self) { index in
                let cards = registry.enabledModules.filter { layout.pageIndex(forModuleID: $0.id) == index }
                let selected = pinned && layout.currentPage == index
                let names = cards.isEmpty ? "空白页" : cards.map(\.title).joined(separator: "、")
                Button { onPreviewPage(index) } label: {
                    VStack(spacing: 6) {
                        Text("第 \(index + 1) 页").font(.caption.weight(.medium))
                        HStack(spacing: 3) {
                            ForEach(cards.prefix(2), id: \.id) { Image(systemName: $0.icon) }
                            if cards.count > 2 { Text("+\(cards.count - 2)").monospacedDigit() }
                            if cards.isEmpty { Image(systemName: "minus") }
                        }
                        .font(.system(size: 10)).frame(height: 13)
                    }
                    .frame(maxWidth: .infinity, minHeight: 49)
                    .foregroundStyle(selected ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                    .background(RoundedRectangle(cornerRadius: 9).fill(
                        selected ? AnyShapeStyle(.tint.opacity(0.14)) : AnyShapeStyle(.primary.opacity(0.055))))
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

    private func moduleList(_ modules: [any NotchModule], enabled: Bool) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(modules.enumerated()), id: \.element.id) { index, module in
                if index > 0 { Divider().padding(.leading, 56) }
                PreferenceRow {
                    Image(systemName: module.icon)
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(enabled ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                        .frame(width: 32, height: 32)
                        .background(enabled ? AnyShapeStyle(.tint.opacity(0.11)) : AnyShapeStyle(.primary.opacity(0.055)),
                                    in: RoundedRectangle(cornerRadius: 9))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(module.title).fontWeight(.medium)
                        if !module.summary.isEmpty {
                            Text(module.summary).font(.caption).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if enabled && layout.pageCount > 1 {
                        Picker("所在页", selection: Binding(get: { layout.pageIndex(forModuleID: module.id) },
                            set: { layout.setPageIndex($0, forModuleID: module.id) })) {
                            ForEach(0..<layout.pageCount, id: \.self) { Text("第 \($0 + 1) 页").tag($0) }
                        }.labelsHidden().accessibilityLabel(module.title + "所在页").frame(width: 81)
                    }
                    if let configurable = module as? any ConfigurableModule {
                        ModuleSettingsButton(module: configurable)
                    }
                    Toggle(module.title, isOn: Binding(get: { registry.isEnabled(module) },
                                                       set: { change(module, to: $0) }))
                        .labelsHidden().accessibilityLabel(module.title)
                    if registry.canRemove(module) || (enabled && modules.count > 1) {
                        more(module, enabled: enabled, index: index, count: modules.count)
                    }
                }
            }
        }
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.82), in: RoundedRectangle(cornerRadius: 13))
        .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(.primary.opacity(0.09)))
        .animateChange(.layout, for: modules.map(\.id))
    }

    private func more(_ module: any NotchModule, enabled: Bool, index: Int, count: Int) -> some View {
        Menu {
            if enabled && count > 1 {
                Button("上移", systemImage: "arrow.up") { registry.move(module, by: -1, enabledOnly: true) }
                    .disabled(index == 0)
                Button("下移", systemImage: "arrow.down") { registry.move(module, by: 1, enabledOnly: true) }
                    .disabled(index + 1 == count)
            }
            if registry.canRemove(module) {
                if enabled && count > 1 { Divider() }
                Button("移除模块…", systemImage: "trash", role: .destructive) {
                    let warning = (module as? any ModuleWithTemporaryWork)?.disableWarning
                    pending = Confirmation(title: "移除“\(module.title)”？",
                        detail: [warning, "临时内容会清空。保留偏好、页面位置和已保存的项目，文件原件不受影响。可从「已移除」重新添加。"]
                            .compactMap { $0 }.joined(separator: "\n"), action: "移除") { registry.remove(module) }
                }
            }
        } label: {
            Image(systemName: "ellipsis").frame(width: 26, height: 26).contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .accessibilityLabel(module.title + "更多操作").help("管理" + module.title)
    }

    private func change(_ module: any NotchModule, to enabled: Bool) {
        if !enabled, let warning = (module as? any ModuleWithTemporaryWork)?.disableWarning {
            pending = Confirmation(title: "停用“\(module.title)”？", detail: warning, action: "停用") {
                registry.setEnabled(false, for: module)
            }
        } else {
            registry.setEnabled(enabled, for: module)
        }
    }
}
