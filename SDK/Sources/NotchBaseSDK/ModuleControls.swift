import SwiftUI

/// 仅显示数量或日期。文字原文、文件名和日程标题留在展开的卡片内。
public struct CompactSummary<Model: NotchModule & ObservableObject>: View {
    @ObservedObject var model: Model
    let title: String
    let value: (Model) -> String

    public init(model: Model, title: String, value: @escaping (Model) -> String) {
        self.model = model
        self.title = title
        self.value = value
    }

    public var body: some View {
        let text = value(model)
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 5) {
                Image(systemName: model.icon).foregroundStyle(.mint)
                Text(title).foregroundStyle(.white.opacity(0.75))
                Text(text)
            }.fixedSize()
            HStack(spacing: 4) {
                Image(systemName: model.icon).foregroundStyle(.mint)
                Text(text)
            }.fixedSize()
            Image(systemName: model.icon).foregroundStyle(.mint)
        }
        .font(.system(size: 11, weight: .semibold)).monospacedDigit()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(model.title)
        .accessibilityValue(text)
    }
}

/// 等高分组列表只测量和摆放当前组的真实行。末组余下的位置不创建控件或拖放区域。
public struct CardPageRows: Layout {
    let slots: Int
    let gap: CGFloat
    let allowsColumns: Bool

    public init(slots: Int, gap: CGFloat = 5, allowsColumns: Bool = false) {
        self.slots = max(0, slots)
        self.gap = gap.isFinite ? max(0, gap) : 5
        self.allowsColumns = allowsColumns
    }

    private func columns(_ width: CGFloat?) -> Int {
        allowsColumns && slots > 1 && (width ?? 0) >= 510 ? 2 : 1
    }

    public func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard slots > 0, !subviews.isEmpty else { return .zero }
        let count = columns(proposal.width)
        let rowProposal = ProposedViewSize(width: proposal.width.map { count == 2 ? ($0 - gap) / 2 : $0 }, height: nil)
        var row = CGSize.zero
        for view in subviews {
            let size = view.sizeThatFits(rowProposal)
            row.width = max(row.width, size.width)
            row.height = max(row.height, size.height)
        }
        let rows = 1 + (slots - 1) / count
        return CGSize(width: count == 2 ? row.width * 2 + gap : row.width,
                      height: (row.height + gap) * CGFloat(rows) - gap)
    }

    public func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard slots > 0 else { return }
        let count = columns(bounds.width)
        let rows = 1 + (slots - 1) / count
        let step = (bounds.height + gap) / CGFloat(rows)
        let column = (bounds.width + gap) / CGFloat(count)
        for (index, view) in subviews.enumerated() {
            let x = bounds.minX + CGFloat(index % count) * column
            let y = bounds.minY + CGFloat(index / count) * step
            let width = index == slots - 1 && slots % count == 1 ? bounds.width : column - gap
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(width: max(0, width), height: max(0, step - gap)))
        }
    }
}

/// 页码按最大位数占位，连续点按时从第 9 组到第 10 组也不会挪动左右按钮。
public struct CardPageControls: View {
    let subject: String
    let page: Int
    let count: Int
    let turn: (Bool) -> Void

    /// page 从 0 开始。用户请求下一组时 turn 收到 true。
    public init(subject: String, page: Int, count: Int, turn: @escaping (Bool) -> Void) {
        self.subject = subject
        self.count = max(1, count)
        self.page = min(max(0, page), self.count - 1)
        self.turn = turn
    }

    public var body: some View {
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
        .fixedSize()
    }
}

public struct PreferenceGroup<Content: View>: View {
    let title: String
    let content: Content

    public init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 0) { content }
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(nsColor: .controlBackgroundColor).opacity(0.82), in: RoundedRectangle(cornerRadius: 13))
                .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(.primary.opacity(0.09)))
        }
    }
}

public struct PreferenceToggle: View {
    let title: String
    @Binding var isOn: Bool

    public init(_ title: String, isOn: Binding<Bool>) {
        self.title = title
        self._isOn = isOn
    }

    public var body: some View {
        Text(title).accessibilityHidden(true)
        Spacer()
        Toggle(title, isOn: $isOn).labelsHidden()
    }
}

public struct PreferenceRow<Content: View>: View {
    @ViewBuilder let content: () -> Content

    public init(@ViewBuilder content: @escaping () -> Content) { self.content = content }

    public var body: some View {
        HStack(spacing: 10, content: content)
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .frame(maxWidth: .infinity, minHeight: 45, alignment: .leading)
    }
}

/// 面板标题栏里的圆形图标按钮。
public struct IconButton: View {
    let systemName: String
    let accessibilityLabel: String
    let active: Bool
    let action: () -> Void

    public init(systemName: String, accessibilityLabel: String, active: Bool = false, action: @escaping () -> Void) {
        self.systemName = systemName
        self.accessibilityLabel = accessibilityLabel
        self.active = active
        self.action = action
    }

    @State private var isHovering = false

    public var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 11, weight: .semibold))
                .frame(width: 24, height: 24)
                .background(Circle().fill(active ? Color.mint.opacity(0.17) : .white.opacity(isHovering ? 0.16 : 0.07)))
                .contentShape(Circle())
        }
        .buttonStyle(IslandPressStyle())
        .foregroundStyle(active ? Color.mint : .white.opacity(isHovering ? 1 : 0.75))
        .help(accessibilityLabel)
        .accessibilityLabel(accessibilityLabel)
        .onHover { isHovering = $0 }
        .animateChange(.feedback, for: isHovering)
        .animateChange(.feedback, for: active)
    }
}

/// 面板里的胶囊按钮。
public struct NotchButton: View {
    let title: String
    let action: () -> Void

    public init(title: String, action: @escaping () -> Void) {
        self.title = title
        self.action = action
    }

    public var body: some View {
        Button(title, action: action)
            .buttonStyle(NotchButtonStyle())
    }
}

private struct NotchButtonStyle: ButtonStyle {
    @Environment(\.islandMotion) private var motion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(.white.opacity(0.92))
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .background(HoverCapsule(isPressed: configuration.isPressed))
            .contentShape(Capsule())
            .scaleEffect(configuration.isPressed && !motion.reduced ? 0.97 : 1)
            .animation(motion.press, value: configuration.isPressed)
    }
}

private struct HoverCapsule: View {
    let isPressed: Bool

    @State private var isHovering = false

    var body: some View {
        Capsule()
            .fill(.white.opacity(isPressed ? 0.2 : (isHovering ? 0.14 : 0.09)))
            .onHover { isHovering = $0 }
            .animateChange(.feedback, for: isHovering)
    }
}
