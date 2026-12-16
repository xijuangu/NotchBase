import SwiftUI

struct ModuleSettingsButton: View {
    let module: any ConfigurableModule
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
        .sheet(isPresented: $isPresented) {
            ModuleSettingsSheet(module: module)
        }
    }
}

struct ModuleSettingsSheet: View {
    let module: any ConfigurableModule
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 11) {
                Image(systemName: module.icon)
                    .font(.system(size: 19, weight: .medium))
                    .foregroundStyle(.tint)
                    .frame(width: 40, height: 40)
                    .background(.tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(module.title).font(.system(size: 17, weight: .semibold))
                    Text("模块设置 · 更改即时生效").font(.caption).foregroundStyle(.secondary)
                }
            }
            module.makeSettingsView()
            HStack {
                Button("恢复默认设置") { module.restoreDefaults() }
                    .help("只重置当前模块的偏好")
                Spacer()
                Button("完成") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 428)
        .toggleStyle(.switch)
        .onExitCommand { dismiss() }
    }
}
