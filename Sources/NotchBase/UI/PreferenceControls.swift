import SwiftUI

/// 等高分组列表只测量和摆放当前组的真实行。末组余下的位置不创建控件或拖放区域。
struct CardPageRows: Layout {
    let slots: Int
    var gap: CGFloat = 5

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard slots > 0, !subviews.isEmpty else { return .zero }
        let rowProposal = ProposedViewSize(width: proposal.width, height: nil)
        var row = CGSize.zero
        for view in subviews {
            let size = view.sizeThatFits(rowProposal)
            row.width = max(row.width, size.width)
            row.height = max(row.height, size.height)
        }
        return CGSize(width: row.width, height: (row.height + gap) * CGFloat(slots) - gap)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard slots > 0 else { return }
        let step = (bounds.height + gap) / CGFloat(slots)
        for (index, view) in subviews.enumerated() {
            view.place(at: CGPoint(x: bounds.minX, y: bounds.minY + CGFloat(index) * step),
                       proposal: ProposedViewSize(width: bounds.width, height: max(0, step - gap)))
        }
    }
}

/// 页码按最大位数占位，连续点按时从第 9 组到第 10 组也不会挪动左右按钮。
struct CardPageControls: View {
    let subject: String
    let page: Int
    let count: Int
    let turn: (Bool) -> Void

    var body: some View {
        HStack(spacing: 6) {
            IconButton(systemName: "chevron.left", accessibilityLabel: "上一组" + subject) { turn(false) }
            ZStack {
                Text("\(count) / \(count)").hidden()
                Text("\(page + 1) / \(count)")
            }
            .monospacedDigit().lineLimit(1)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(subject + "分组")
            .accessibilityValue("第 \(page + 1) 组，共 \(count) 组")
            .accessibilityAdjustableAction { turn($0 == .increment) }
            IconButton(systemName: "chevron.right", accessibilityLabel: "下一组" + subject) { turn(true) }
        }
    }
}

struct PreferenceGroup<Content: View>: View {
    let title: String
    let content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 0) { content }
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(nsColor: .controlBackgroundColor).opacity(0.82), in: RoundedRectangle(cornerRadius: 13))
                .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(.primary.opacity(0.09)))
        }
    }
}

struct PreferenceToggle: View {
    let title: String
    @Binding var isOn: Bool

    init(_ title: String, isOn: Binding<Bool>) {
        self.title = title
        self._isOn = isOn
    }

    var body: some View {
        Text(title).accessibilityHidden(true)
        Spacer()
        Toggle(title, isOn: $isOn).labelsHidden()
    }
}

struct PreferenceRow<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        HStack(spacing: 10, content: content)
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .frame(maxWidth: .infinity, minHeight: 45, alignment: .leading)
    }
}
