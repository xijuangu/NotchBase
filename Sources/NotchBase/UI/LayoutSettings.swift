import SwiftUI
#if canImport(NotchBaseSDK)
import NotchBaseSDK
#endif
import UniformTypeIdentifiers

struct LayoutSettings: View {
    @ObservedObject var registry: ModuleRegistry
    @ObservedObject var library: ModuleLibrary
    @State private var importing = false
    @State private var targeted = false
    @ObservedObject var layout: PageLayout
    @ObservedObject var settings: AppSettings
    let previewing: Bool
    let onPreviewPage: (Int) -> Void
    let onPreviewModule: (String) -> Void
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
                Button { importing = true } label: {
                    Label(library.reading ? "读取中" : "导入模块…", systemImage: "square.and.arrow.down")
                }
                .disabled(library.busy)
                .keyboardShortcut("o", modifiers: .command)
                .help("选择或拖入共享卡片（.notchmodule）或原生模块（.notchplugin）")
                .accessibilityLabel("导入模块")
                if !registry.removedBundles.isEmpty {
                    Menu {
                        Section("重新添加并启用") {
                            ForEach(registry.removedBundles) { item in
                                Button(item.title) { registry.restore(item.id) }
                            }
                        }
                    } label: {
                        Label("已移除 · \(registry.removedBundles.count)", systemImage: "arrow.counterclockwise")
                    }.fixedSize().help("重新添加随附模块，保留原有设置")
                }
                if !registry.enabledIDs.isEmpty || layout.pageCount > 1 { pages }
            }
            if library.plugins.safeMode {
                Label("安全模式下，原生模块已暂停。可在「…」中停用或移除模块。", systemImage: "shield")
                    .font(.callout).foregroundStyle(.secondary)
            }
            if let notice = library.lastImport,
               let module = registry.modules.first(where: { $0.id == notice.moduleID }) {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.tint)
                    Text("「" + module.title + "」" + notice.result + (registry.isEnabled(module) ? "" : "，仍处于停用状态"))
                        .lineLimit(1).truncationMode(.middle)
                    Spacer()
                    if registry.isEnabled(module) {
                        Button("查看模块") { onPreviewModule(notice.moduleID) }
                    }
                    Button { library.lastImport = nil } label: { Image(systemName: "xmark") }
                        .buttonStyle(.plain).accessibilityLabel("关闭提示")
                }
                .padding(10).background(.tint.opacity(0.08), in: RoundedRectangle(cornerRadius: 9))
                .task(id: notice.requestID) {
                    try? await Task.sleep(for: .seconds(10))
                    if !Task.isCancelled, library.lastImport == notice { library.lastImport = nil }
                }
            }
            if registry.enabledIDs.isEmpty {
                empty
            } else if layout.pageCount > 1 {
                pageGroups
            } else {
                moduleList(registry.enabledModules, enabled: true)
            }
            if !inactive.isEmpty {
                Text("未启用 · \(inactive.count)").font(.system(size: 13, weight: .semibold))
                    .padding(.top, 5)
                moduleList(inactive, enabled: false)
            }
        }
        .contentShape(Rectangle())
        .dropDestination(for: URL.self) { urls, _ in
            guard !urls.isEmpty, !library.busy else { return false }
            return library.open(urls)
        } isTargeted: { targeted = $0 }
        .overlay {
            if targeted {
                RoundedRectangle(cornerRadius: 12).strokeBorder(.tint, style: StrokeStyle(lineWidth: 2, dash: [6]))
                    .background(.tint.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
                    .overlay {
                        Label("松开以预览模块", systemImage: "square.and.arrow.down")
                            .font(.headline).padding(.horizontal, 18).padding(.vertical, 11)
                            .background(.regularMaterial, in: Capsule())
                            .shadow(color: .black.opacity(0.1), radius: 6, y: 2)
                    }.allowsHitTesting(false)
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.notchBaseCard, .notchBasePlugin]) { result in
            switch result {
            case .success(let url): library.open([url])
            case .failure(let error) where (error as NSError).code == NSUserCancelledError: break
            case .failure(let error): library.error = error.localizedDescription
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
                Text("在下方启用模块").fontWeight(.medium)
            } else if !registry.removedBundles.isEmpty {
                Text("从「已移除」重新添加模块").fontWeight(.medium)
            } else {
                Link("查看模块安装指南 ↗", destination: URL(string: "https://github.com/xijuangu/NotchBase/blob/main/docs/INSTALL-MODULES.md")!)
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
        // 继承设置窗口的 .switch 会让菜单里的内联页数选项和记忆开关全部变灰。
        .toggleStyle(.automatic)
        .fixedSize().accessibilityLabel("设置面板页数，当前 \(layout.pageCount) 页")
        .help("调整页数和翻页偏好")
    }

    private func setPageCount(_ count: Int) {
        guard count < layout.pageCount else { layout.setPageCount(count); return }
        pending = Confirmation(title: "将面板页数减至 \(count) 页？",
                               detail: "后续页面的模块会移到第 \(count) 页。再次增加页数时，需手动移回。",
                               action: "减少页数") { layout.setPageCount(count) }
    }

    private var pageGroups: some View {
        let groups = layout.modulesByPage(in: registry)
        return VStack(spacing: 16) {
            ForEach(groups.indices, id: \.self) { index in
                let cards = groups[index]
                let selected = previewing && layout.currentPage == index
                VStack(alignment: .leading, spacing: 7) {
                    HStack(spacing: 10) {
                        HStack(spacing: 7) {
                            Text("第 \(index + 1) 页").font(.system(size: 13, weight: .semibold))
                            Text(cards.isEmpty ? "空白页" : "\(cards.count) 个模块")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityAddTraits(.isHeader)
                        Spacer()
                        if cards.isEmpty { populatePage(index) }
                        Button { onPreviewPage(index) } label: {
                            Label(selected ? "结束预览" : "预览", systemImage: selected ? "eye.slash" : "eye")
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel(selected ? "结束第 \(index + 1) 页预览" : "预览第 \(index + 1) 页")
                        .accessibilityAddTraits(selected ? .isSelected : [])
                        .help(selected ? "结束预览，恢复原来的面板状态" : "在面板上预览第 \(index + 1) 页")
                    }
                    if !cards.isEmpty { moduleList(cards, enabled: true) }
                }
            }
        }
        .animateChange(.layout, for: groups.map { $0.map(\.id) })
    }

    private func populatePage(_ index: Int) -> some View {
        Menu("移入模块") {
            ForEach(registry.enabledModules, id: \.id) { module in
                let source = layout.pageIndex(forModuleID: module.id)
                Button("\(module.title) · 第 \(source + 1) 页") {
                    layout.setPageIndex(index, forModuleID: module.id)
                }
            }
        }
        .fixedSize()
        .accessibilityLabel("将模块移到第 \(index + 1) 页")
        .help("从其他页面移入一个已启用模块")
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
                        HStack(spacing: 5) {
                            Text(verbatim: module.title).fontWeight(.medium)
                            if registry.isPlugin(module) {
                                Image(systemName: "puzzlepiece.extension").font(.caption)
                                    .foregroundStyle(.secondary).help("已安装的原生模块")
                                    .accessibilityLabel("原生模块")
                            }
                        }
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
                    if !enabled && layout.pageCount > 1 {
                        let page = layout.pageIndex(forModuleID: module.id) + 1
                        Text("第 \(page) 页").font(.caption).foregroundStyle(.secondary)
                            .help("重新启用时回到第 \(page) 页")
                    }
                    if module is any ConfigurableModule || module.supportsCompactNotices {
                        ModuleSettingsButton(module: module, notices: module.supportsCompactNotices
                                             ? settings.noticeSelection(for: module.id) : nil) {
                            // 模块偏好可能改变 SDK 理想宽度。关闭设置时重测一次，避免随每次采样重排。
                            if registry.isEnabled(module) { registry.objectWillChange.send() }
                        }
                    }
                    Toggle(module.title, isOn: Binding(get: { registry.isEnabled(module) },
                                                       set: { change(module, to: $0) }))
                        .labelsHidden().accessibilityLabel(module.title)
                        .disabled(library.plugins.safeMode && registry.isPlugin(module))
                    if module is SharedCardModule || registry.isPlugin(module) || registry.canRemove(module) || (enabled && modules.count > 1) {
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
                Button("上移", systemImage: "arrow.up") { layout.moveWithinPage(module, by: -1, in: registry) }
                    .disabled(index == 0)
                Button("下移", systemImage: "arrow.down") { layout.moveWithinPage(module, by: 1, in: registry) }
                    .disabled(index + 1 == count)
            }
            if let shared = module as? SharedCardModule {
                if enabled && count > 1 { Divider() }
                Button("查看与导出…", systemImage: "square.and.arrow.up") {
                    library.inspect(shared.card)
                }
                Button("移除共享卡片…", systemImage: "trash", role: .destructive) {
                    pending = Confirmation(title: "移除「\(shared.title)」？",
                        detail: "将删除已安装的卡片。原文件会保留，可随时重新导入。",
                        action: "移除") { library.remove(shared, from: layout) }
                }
            } else if registry.isPlugin(module) {
                if enabled && count > 1 { Divider() }
                Button("来源与版本…", systemImage: "info.circle") {
                    library.showPlugin(module.id)
                }
                if !enabled && registry.shouldLoadPlugin(module.id) {
                    Button("下次启动时保持停用", systemImage: "pause.circle") {
                        registry.keepPluginDisabled(module)
                    }
                }
                Button("移除原生模块…", systemImage: "trash", role: .destructive) {
                    pending = Confirmation(title: "移除「\(module.title)」？",
                        detail: removalDetail(module, summary: "将删除已安装的模块并撤销信任。原文件会保留，重新导入时需再次确认。"),
                        action: "移除") { library.removePlugin(module, from: layout) }
                }
            } else if registry.canRemove(module) {
                if enabled && count > 1 { Divider() }
                Button("移除模块…", systemImage: "trash", role: .destructive) {
                    pending = Confirmation(title: "移除「\(module.title)」？",
                        detail: removalDetail(module, summary: "可从「已移除」重新添加，沿用原来的设置和页面。"),
                        action: "移除") {
                            if !registry.remove(module) {
                                library.error = "未能移除「\(module.title)」。请检查本机副本后重试。"
                            }
                        }
                }
            }
        } label: {
            Image(systemName: "ellipsis").frame(width: 26, height: 26).contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .accessibilityLabel(module.title + "更多操作").help("管理" + module.title)
    }

    private func removalDetail(_ module: any NotchModule, summary: String) -> String {
        let work = module as? any ModuleWithTemporaryWork
        let shelf = module as? any ShelfRestoring
        let warning = work?.disableWarning ?? work?.editorCloseWarning
        let deferred = module is any DeferredModule ? "模块尚未加载，单独保存的数据可能仍在这台 Mac 上。" : nil
        return [warning, shelf?.removalDescription, deferred, summary].compactMap { $0 }.joined(separator: "\n")
    }

    private func change(_ module: any NotchModule, to enabled: Bool) {
        if enabled, registry.isPlugin(module) {
            library.enablePlugin(module)
        } else if !enabled, let warning = (module as? any ModuleWithTemporaryWork)?.disableWarning {
            pending = Confirmation(title: "停用「\(module.title)」？", detail: warning, action: "停用") {
                registry.setEnabled(false, for: module)
            }
        } else {
            registry.setEnabled(enabled, for: module)
        }
    }
}
