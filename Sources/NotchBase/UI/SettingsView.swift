import SwiftUI
#if canImport(NotchBaseSDK)
import NotchBaseSDK
#endif

private enum PreferencesPage: String, CaseIterable {
    case modules = "模块与页面"
    case notch = "面板与交互"
    case general = "通用"

    var symbol: String {
        switch self {
        case .modules: "square.grid.2x2"
        case .notch: "rectangle.topthird.inset.filled"
        case .general: "gearshape"
        }
    }
}

struct SettingsView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var registry: ModuleRegistry
    @ObservedObject var library: ModuleLibrary
    @ObservedObject var pageLayout: PageLayout
    @ObservedObject var session: PanelSession
    @ObservedObject var launchAtLogin: LaunchAtLogin
    let version: String
    let onPreview: (Int?, String?) -> Void
    let onActions: () -> Void
    let onQuit: () -> Void

    @State private var page = PreferencesPage.modules
    @Namespace private var selection
    @Environment(\.islandMotion) private var motion
    @Environment(\.colorScheme) private var scheme

    private var accent: Color {
        scheme == .dark ? .mint : Color(red: 0.015, green: 0.48, blue: 0.46)
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider()
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text(page.rawValue).font(.system(size: 21, weight: .bold))
                        .contentTransition(.opacity)
                        .animation(motion.feedback, value: page)
                    Spacer()
                    Button(action: onActions) {
                        Label("快捷操作", systemImage: "bolt")
                    }
                    .disabled(registry.enabledIDs.isEmpty)
                    .keyboardShortcut("k", modifiers: .command)
                    .help("查看已启用模块的快捷操作（⌘K）")
                    Button { onPreview(nil, nil) } label: {
                        Label(session.isPreviewing ? "结束预览" : "预览面板",
                              systemImage: session.isPreviewing ? "chevron.up" : "rectangle.on.rectangle")
                    }
                    .controlSize(.regular)
                    .contentTransition(.opacity)
                    .animation(motion.feedback, value: session.isPreviewing)
                    .help(session.isPreviewing ? "结束预览，恢复原来的面板状态" : "预览当前页面，关闭设置时结束")
                }
                .padding(.horizontal, 28)
                .padding(.top, 38)
                .padding(.bottom, 14)
                ZStack(alignment: .topLeading) {
                    ScrollViewReader { proxy in
                        ScrollView {
                            VStack(alignment: .leading, spacing: 20) {
                                switch page {
                                case .modules:
                                    Text(openingHint).id("module-list")
                                        .font(.callout).foregroundStyle(.secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                    LayoutSettings(registry: registry, library: library, layout: pageLayout, settings: settings,
                                                   previewing: session.isPreviewing, onPreviewPage: { onPreview($0, nil) },
                                                   onPreviewModule: { module in
                                                       onPreview(pageLayout.pageIndex(forModuleID: module), module)
                                                   })
                                case .notch: NotchSettings(settings: settings, registry: registry)
                                case .general: general
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 28)
                            .padding(.bottom, 26)
                        }
                        .scrollBounceBehavior(.basedOnSize)
                        .id(page)
                        .onChange(of: library.lastImport) {
                            if library.lastImport != nil { proxy.scrollTo("module-list", anchor: .top) }
                        }
                    }
                    .transition(motion.pageTransition)
                }
                .animation(motion.page, value: page)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Color(nsColor: .windowBackgroundColor))
        }
        .tint(accent)
        .toggleStyle(.switch)
        .frame(minWidth: 690, minHeight: 480)
        .ignoresSafeArea()
        .onChange(of: library.review?.id) {
            if library.review != nil { page = .modules }
        }
        .onChange(of: library.pluginReview?.id) {
            if library.pluginReview != nil { page = .modules }
        }
        .sheet(item: $library.review) { review in
            SharedCardReview(review: review, layout: pageLayout) { page in
                if library.confirm(review), review.prior == nil {
                    pageLayout.setPageIndex(page, forModuleID: review.card.moduleID)
                }
            }
            .tint(accent)
            .background(Color(nsColor: .windowBackgroundColor))
        }
        .sheet(item: $library.pluginReview) { review in
            PluginReview(review: review, layout: pageLayout) {
                library.confirm(review, in: pageLayout)
            }
            .tint(accent)
            .background(Color(nsColor: .windowBackgroundColor))
        }
        .alert("无法打开模块", isPresented: Binding(
            get: { library.error != nil }, set: { if !$0 { library.error = nil } }
        )) {
            Button("好", role: .cancel) {}
        } message: { Text(library.error ?? "") }
    }

    private var openingHint: String {
        if settings.alwaysShowCompact && settings.hoverMode != .expand {
            return "点击屏幕顶部的紧凑提示可查看对应模块。用「…」调整顺序或移除模块。"
        }
        return switch settings.hoverMode {
        case .peek: "鼠标移到屏幕顶部中央，点击紧凑提示展开面板。用「…」调整顺序或移除模块。"
        case .expand: "鼠标移到屏幕顶部中央即可展开面板。用「…」调整顺序或移除模块。"
        case .off: "可从菜单栏的 NotchBase 图标展开面板。用「…」调整顺序或移除模块。"
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable().frame(width: 42, height: 42)
                    .accessibilityHidden(true)
                Text("NotchBase").font(.system(size: 16, weight: .bold, design: .rounded))
            }
            .padding(.top, 40)
            .padding(.leading, 2)
            .padding(.bottom, 20)

            ForEach(PreferencesPage.allCases, id: \.self) { section in
                let selected = page == section
                Button { page = section } label: {
                    HStack(spacing: 10) {
                        Image(systemName: section.symbol)
                            .font(.system(size: 14, weight: .medium))
                            .frame(width: 20)
                            .foregroundStyle(selected ? accent : .secondary)
                        Text(section.rawValue)
                            .font(.system(size: 13, weight: selected ? .semibold : .regular))
                    }
                    .padding(.horizontal, 10)
                    .frame(maxWidth: .infinity, minHeight: 35, alignment: .leading)
                    .background {
                        if selected {
                            RoundedRectangle(cornerRadius: 9).fill(accent.opacity(0.13))
                                .matchedGeometryEffect(id: "section", in: selection)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(IslandPressStyle())
                .accessibilityAddTraits(selected ? .isSelected : [])
                .keyboardShortcut(section == .modules ? "1" : section == .notch ? "2" : "3", modifiers: .command)
            }

            Spacer()
            HStack {
                Spacer()
                Button(action: onQuit) {
                    Image(systemName: "power").frame(width: 24, height: 24)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("退出 NotchBase")
                .accessibilityLabel("退出 NotchBase")
                .keyboardShortcut("q", modifiers: .command)
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 15)
        }
        .padding(.horizontal, 12)
        .frame(width: 180)
        .animation(motion.page, value: page)
        .background(.regularMaterial)
    }

    private var buildLabel: String {
        #if NOTCHBASE_LOCAL
        return "个人版"
        #else
        return "标准版"
        #endif
    }

    @ViewBuilder private var general: some View {
        PreferenceGroup("启动与访问") {
            PreferenceRow {
                PreferenceToggle("登录时启动", isOn: Binding(
                    get: { launchAtLogin.isEnabled || launchAtLogin.requiresApproval },
                    set: { launchAtLogin.setEnabled($0) }))
            }
            if launchAtLogin.requiresApproval {
                PreferenceRow {
                    Text("请在系统设置的登录项中允许 NotchBase 启动。").font(.caption)
                    Spacer()
                    Button("打开登录项") { launchAtLogin.openSettings() }
                }
            }
            if let message = launchAtLogin.errorMessage {
                PreferenceRow { Text(message).font(.caption).foregroundStyle(.red) }
            }
            Divider()
            PreferenceRow {
                PreferenceToggle("显示菜单栏图标", isOn: $settings.showStatusItem)
                    .disabled(settings.hoverMode == .off)
            }
        }
        Text(settings.hoverMode == .off
             ? "悬停已关闭。点击屏幕右上角的 NotchBase 图标，选择「展开面板」。"
             : "菜单栏图标位于屏幕右上角。隐藏后，可从「应用程序」再次打开 NotchBase 进入设置。")
            .font(.callout).foregroundStyle(.secondary)

        PreferenceGroup("关于") {
            PreferenceRow {
                VStack(alignment: .leading, spacing: 4) {
                    Text("NotchBase").fontWeight(.semibold)
                    Text("\(buildLabel) · 版本 \(version)").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("在访达中显示") {
                    NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
                }
            }
            Divider()
            PreferenceRow {
                Label("使用与扩展", systemImage: "book")
                Spacer()
                Link("使用指南", destination: URL(string: "https://github.com/xijuangu/NotchBase/blob/main/docs/USAGE.md")!)
                Link("安装模块", destination: URL(string: "https://github.com/xijuangu/NotchBase/blob/main/docs/INSTALL-MODULES.md")!)
                Link("开发模块", destination: URL(string: "https://github.com/xijuangu/NotchBase/blob/main/docs/NATIVE-MODULES.md")!)
            }
            Divider()
            PreferenceRow {
                Text("开源组件 · DynamicNotchKit").foregroundStyle(.secondary)
                Spacer()
                if let license = Bundle.main.url(forResource: "DynamicNotchKit-LICENSE", withExtension: "txt") {
                    Button("查看许可") { NSWorkspace.shared.open(license) }
                }
            }
        }
    }
}
