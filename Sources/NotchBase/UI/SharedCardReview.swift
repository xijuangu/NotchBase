import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    static let notchBasePlugin = UTType(exportedAs: "dev.notchbase.native-plugin", conformingTo: .json)
    static let notchBaseCard = UTType(exportedAs: "dev.notchbase.shared-card", conformingTo: .json)
}

struct SharedCardReview: View {
    let review: ModuleLibrary.Review
    let layout: PageLayout
    let confirm: (Int) -> Void
    @State private var placement = 0
    @Environment(\.dismiss) private var dismiss
    @State private var exportError: String?

    private var card: SharedCard { review.card }
    private var hasLinks: Bool { card.items.contains { $0.kind == .link } }
    private var hasCopy: Bool { card.items.contains { $0.kind == .copy } }
    private var notice: String {
        var details = ["署名由分享者填写，请核对来源。卡片以明文保存在本机。"]
        if hasLinks { details.append("点按卡片上的链接可打开网页。") }
        if hasCopy { details.append("点按复制按钮可将文字存入剪贴板。") }
        return details.joined()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Image(systemName: card.icon)
                    .font(.system(size: 21, weight: .medium))
                    .foregroundStyle(.tint)
                    .frame(width: 44, height: 44)
                    .background(.tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                VStack(alignment: .leading, spacing: 3) {
                    Text(card.title).font(.title2.bold()).lineLimit(2)
                    Text("共享卡片 · \(card.author) · 第 \(card.version) 版")
                        .font(.callout).foregroundStyle(.secondary).lineLimit(2)
                        .help(card.id)
                        .accessibilityHint(card.id)
                }
            }
            VStack(alignment: .leading, spacing: 5) {
                if review.installed {
                    Text("已安装此版本").fontWeight(.medium)
                } else if let old = review.prior {
                    Text("将替换“\(old.title)”第 \(old.version) 版，保留开关、排序和所在页。")
                        .fontWeight(.medium)
                } else {
                    Text("请核对以下 \(card.items.count) 项内容").fontWeight(.medium)
                }
            }
            ViewThatFits(in: .vertical) {
                contents.fixedSize(horizontal: false, vertical: true)
                ScrollView { contents }.scrollIndicatorsFlash(onAppear: true)
            }
            .frame(maxHeight: 210).fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .top, spacing: 7) {
                Image(systemName: "info.circle").foregroundStyle(.secondary)
                Text(notice)
                    .font(.callout).fixedSize(horizontal: false, vertical: true).foregroundStyle(.secondary)
            }
            if review.prior == nil {
                ImportDestination(layout: layout, selection: $placement)
            }
            HStack {
                if review.installed {
                    Button { export() } label: { Label("导出副本…", systemImage: "square.and.arrow.up") }
                    Spacer()
                    Button("完成") { dismiss() }.keyboardShortcut(.defaultAction)
                } else {
                    Spacer()
                    Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                    Button(review.prior == nil ? "安装并启用" : "确认更新") { confirm(placement) }
                        .buttonStyle(.borderedProminent)
                }
            }
        }
        .frame(width: 400, alignment: .leading)
        .padding(22)
        .onExitCommand { dismiss() }
        .alert("未能导出副本", isPresented: Binding(get: { exportError != nil }, set: { if !$0 { exportError = nil } })) {
            Button("好", role: .cancel) {}
        } message: { Text(exportError ?? "") }
    }

    private var contents: some View {
        VStack(spacing: 0) {
            ForEach(card.items.indices, id: \.self) { i in
                let item = card.items[i]
                if i > 0 { Divider().padding(.leading, 12) }
                HStack(alignment: .firstTextBaseline, spacing: 9) {
                    Label(item.kind.label, systemImage: item.kind.icon)
                        .font(.caption.weight(.medium)).foregroundStyle(.tint)
                        .frame(width: 58, alignment: .leading)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.title).fontWeight(.medium)
                        Text(verbatim: item.value).font(.system(size: 11.5, design: .monospaced))
                            .foregroundStyle(.secondary).textSelection(.enabled)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, 10).padding(.horizontal, 12)
            }
        }
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 12))
    }

    private func export() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.notchBaseCard]
        panel.nameFieldStringValue = card.id + ".notchmodule"
        panel.prompt = "导出"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try card.exportedData().write(to: url, options: .atomic)
        } catch { exportError = error.localizedDescription }
    }
}
