import SwiftUI
#if canImport(NotchBaseSDK)
import NotchBaseSDK
#endif

struct ModuleSettingsButton: View {
    let module: any NotchModule
    var notices: Binding<Bool>?
    var onDismiss: (() -> Void)?
    @State private var isPresented = false

    var body: some View {
        Button { isPresented = true } label: {
            Image(systemName: "slider.horizontal.3")
                .font(.system(size: 13, weight: .medium))
                .frame(width: 26, height: 26)
                .background(.tint.opacity(0.08), in: RoundedRectangle(cornerRadius: 7))
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .help(module.title + "设置")
        .accessibilityLabel(module.title + "设置")
        .sheet(isPresented: $isPresented, onDismiss: onDismiss) {
            ModuleSettingsSheet(module: module, notices: notices)
        }
    }
}

struct ModuleSettingsSheet: View {
    let module: any NotchModule
    var notices: Binding<Bool>?
    var editorContent: AnyView?
    @Environment(\.dismiss) private var dismiss
    @State private var confirmingReset = false

    // 先把各组设置组合成一张表单，再由 ViewThatFits 在固定和滚动布局之间选择。
    private var settingsContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let notices {
                PreferenceGroup("提醒") {
                    PreferenceRow { PreferenceToggle("紧凑通知", isOn: notices) }
                }
            }
            if let editorContent { editorContent }
            else if let configurable = module as? any ConfigurableModule { configurable.makeSettingsView() }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 11) {
                Image(systemName: module.icon)
                    .font(.system(size: 19, weight: .medium))
                    .foregroundStyle(.tint)
                    .frame(width: 40, height: 40)
                    .background(.tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                    .accessibilityHidden(true)
                Text(module.title + "设置").font(.system(size: 17, weight: .semibold))
            }
            ViewThatFits(in: .vertical) {
                settingsContent.fixedSize(horizontal: false, vertical: true)
                ScrollView { settingsContent }
            }
            .frame(maxHeight: 410, alignment: .top)
            .fixedSize(horizontal: false, vertical: true)
            HStack {
                if let configurable = module as? any ConfigurableModule {
                    Button("恢复默认设置…") { confirmingReset = true }
                        .confirmationDialog("恢复「\(module.title)」的默认设置？", isPresented: $confirmingReset, titleVisibility: .visible) {
                            Button("恢复默认设置", role: .destructive) { configurable.restoreDefaults() }
                        } message: {
                            if let shelf = module as? any ShelfRestoring {
                                Text(shelf.resetDescription)
                            }
                        }
                        .help("恢复\(module.title)的默认设置")
                }
                Spacer()
                Button("完成") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        // 独立编辑窗口已经提供边距，两个入口保留相同的表单宽度。
        .frame(width: 384)
        .padding(editorContent == nil ? 22 : 0)
        .toggleStyle(.switch)
        .onExitCommand { dismiss() }
    }
}
