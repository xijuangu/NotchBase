import SwiftUI

struct ImportDestination: View {
    @ObservedObject var layout: PageLayout
    @Binding var selection: Int

    var body: some View {
        if layout.pageCount > 1 {
            HStack {
                Text("安装到").foregroundStyle(.secondary)
                Spacer()
                Picker("安装到", selection: $selection) {
                    ForEach(0..<layout.pageCount, id: \.self) { index in
                        Text("第 \(index + 1) 页").tag(index)
                    }
                }
                .labelsHidden().fixedSize()
            }
            .onAppear { selection = layout.currentPage }
        }
    }
}

struct PluginReview: View {
    @ObservedObject var review: PluginStore.Review
    let layout: PageLayout
    let confirm: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var showDetails = false

    private var info: PluginPackage.Info { review.receipt.info }
    private var action: String {
        if review.repair { return "重新安装" }
        return review.prior == nil ? "安装并启用" : "确认更新"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 17) {
            HStack(alignment: .top, spacing: 13) {
                Image(systemName: "puzzlepiece.extension.fill")
                    .font(.system(size: 22)).foregroundStyle(.tint)
                    .frame(width: 48, height: 48)
                    .background(.tint.opacity(0.11), in: RoundedRectangle(cornerRadius: 12))
                VStack(alignment: .leading, spacing: 5) {
                    Text(verbatim: info.title).font(.title2.bold()).lineLimit(2)
                    Text("原生模块 · macOS · Apple 芯片").font(.callout).foregroundStyle(.secondary)
                }
            }
            if !info.summary.isEmpty {
                Text(verbatim: info.summary).lineLimit(4).help(info.summary).fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    Text("作者").foregroundStyle(.secondary)
                    Spacer(minLength: 18)
                    Text(verbatim: info.author).lineLimit(2).multilineTextAlignment(.trailing).help(info.author)
                }
                HStack {
                    Text("版本").foregroundStyle(.secondary)
                    Spacer()
                    if let prior = review.prior, prior.info.version != info.version {
                        Text(prior.info.version).foregroundStyle(.secondary)
                        Image(systemName: "arrow.right").foregroundStyle(.tertiary)
                    }
                    Text(info.version).monospacedDigit()
                }
                if review.prior == nil {
                    ImportDestination(layout: layout, selection: $review.placement)
                }
                Divider()
                DisclosureGroup("来源与校验", isExpanded: $showDetails) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(verbatim: review.receipt.filename).lineLimit(2).truncationMode(.middle)
                        Text(verbatim: info.id).foregroundStyle(.secondary)
                        Text("文件 SHA-256").fontWeight(.medium)
                        Text(verbatim: review.receipt.fileHash).font(.system(size: 11, design: .monospaced))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .font(.caption).textSelection(.enabled).padding(.top, 8)
                }
            }
            .padding(14)
            .background(.quaternary.opacity(0.55), in: RoundedRectangle(cornerRadius: 12))
            if !review.installed {
                VStack(alignment: .leading, spacing: 10) {
                    Label {
                        Text("模块会在 NotchBase 中运行，拥有与应用相同的权限。署名由分享者填写。")
                            .font(.callout).fixedSize(horizontal: false, vertical: true)
                    } icon: {
                        Image(systemName: "exclamationmark.shield").foregroundStyle(.orange)
                    }
                    Toggle("我信任此模块的来源", isOn: $review.trusted).toggleStyle(.checkbox)
                        .accessibilityIdentifier("TrustNativePlugin")
                }
                if review.prior != nil {
                    Text("沿用当前开关、顺序和所在页。").font(.callout).foregroundStyle(.secondary)
                }
            }
            HStack {
                Spacer()
                if review.installed {
                    Button("完成") { dismiss() }.keyboardShortcut(.defaultAction)
                } else {
                    Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                    Button(action, action: confirm)
                        .buttonStyle(.borderedProminent).disabled(!review.trusted)
                        .keyboardShortcut(.defaultAction)
                        .accessibilityIdentifier("ConfirmNativePlugin")
                }
            }
        }
        .frame(width: 420, alignment: .leading)
        .padding(22)
        .onExitCommand { dismiss() }
    }
}
