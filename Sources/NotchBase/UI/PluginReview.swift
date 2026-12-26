import SwiftUI

struct ImportDestination: View {
    @ObservedObject var layout: PageLayout
    @Binding var selection: Int
    var moduleID: String? = nil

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
            .onAppear { selection = moduleID.flatMap { layout.rememberedPage(for: $0) } ?? layout.currentPage }
        }
    }
}

struct PluginReview: View {
    @ObservedObject var review: PluginStore.Review
    let layout: PageLayout
    let confirm: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var showDetails = false
    @State private var copied = false

    private var info: PluginPackage.Info { review.receipt.info }
    private func digest(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).fontWeight(.medium)
            Text(verbatim: value).font(.system(size: 11, design: .monospaced))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var action: String {
        if review.restoresOriginal { return "恢复原版" }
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
                    Text("原生模块 · macOS · Apple 芯片（arm64）").font(.callout).foregroundStyle(.secondary)
                }
            }
            if !info.summary.isEmpty {
                Text(verbatim: info.summary).lineLimit(4).help(info.summary).fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    Text("作者署名").foregroundStyle(.secondary)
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
                if let minimum = info.minimumHostVersion {
                    HStack {
                        Text("应用要求").foregroundStyle(.secondary)
                        Spacer()
                        Text("NotchBase \(minimum) 或更高版本")
                    }
                    if !info.featureNames.isEmpty {
                        HStack {
                            Text("模块功能").foregroundStyle(.secondary)
                            Spacer()
                            Text(info.featureNames.joined(separator: "、")).multilineTextAlignment(.trailing)
                        }
                    }
                }
                if review.prior == nil && !review.showsDiagnostic {
                    ImportDestination(layout: layout, selection: $review.placement, moduleID: info.id)
                }
                Divider()
                DisclosureGroup("来源与校验", isExpanded: $showDetails) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(verbatim: "来源文件　" + review.receipt.filename).lineLimit(2).truncationMode(.middle).help(review.receipt.filename)
                        Text(verbatim: "模块标识　" + info.id).foregroundStyle(.secondary)
                        digest("文件 SHA-256", review.receipt.fileHash)
                        digest("程序 SHA-256", info.sha256)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .font(.caption).textSelection(.enabled).padding(.top, 8)
                }
            }
            .padding(14)
            .background(.quaternary.opacity(0.55), in: RoundedRectangle(cornerRadius: 12))
            if let report = review.diagnosticText {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(review.installed ? "模块诊断" : "安装失败").font(.headline)
                        Spacer()
                        Button {
                            let pasteboard = NSPasteboard.general
                            pasteboard.clearContents()
                            copied = pasteboard.setString(report, forType: .string)
                        } label: {
                            Label(copied ? "已复制" : "复制诊断", systemImage: copied ? "checkmark" : "doc.on.doc")
                        }
                        .accessibilityIdentifier("CopyModuleDiagnostic")
                        .help(report)
                    }
                    if review.installed {
                        HStack {
                            Text("最近一次正常加载").foregroundStyle(.secondary)
                            Spacer()
                            Text(review.lastGood).monospacedDigit()
                        }
                    }
                    if let issue = review.issue {
                        HStack(alignment: .firstTextBaseline) {
                            Text("最近问题").foregroundStyle(.secondary)
                            Spacer(minLength: 12)
                            Text(issue).multilineTextAlignment(.trailing)
                        }
                    }
                    if !review.installed {
                        Text("请核对模块要求的版本，或将诊断发给作者。")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    Label {
                        Text("模块会在 NotchBase 内运行，拥有相同权限，可访问文件和网络。署名由分享者填写，请核对来源。")
                            .font(.callout).fixedSize(horizontal: false, vertical: true)
                    } icon: {
                        Image(systemName: "exclamationmark.shield").foregroundStyle(.orange)
                    }
                    Toggle("我信任此模块的来源", isOn: $review.trusted).toggleStyle(.checkbox)
                        .accessibilityIdentifier("TrustNativePlugin")
                }
                if review.restoresOriginal {
                    Text("恢复后保留原有设置、页码和顺序，模块保持停用。").font(.callout).foregroundStyle(.secondary)
                } else if review.prior != nil {
                    Text(review.repair ? "将修复本机副本，保留所在页、顺序和启用状态。" : "更新后保留所在页、顺序和启用状态。").font(.callout).foregroundStyle(.secondary)
                }
            }
            HStack {
                Spacer()
                if review.showsDiagnostic {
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
