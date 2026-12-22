import SwiftUI

/// 展开卡片和紧凑区共用的轻量控件，均可继续使用 SwiftUI 修饰符。
@MainActor
public enum ModuleUI {
    public static func metric(_ text: String, label: String) -> some View {
        Text(text).font(.system(size: 22, weight: .semibold, design: .rounded))
            .monospacedDigit().lineLimit(1).minimumScaleFactor(0.75)
            .accessibilityLabel(label).accessibilityValue(text)
    }

    public static func status(_ text: String, warning: Bool = false) -> some View {
        Text(text).font(.callout).foregroundStyle(warning ? Color.orange : .secondary)
            .lineLimit(2).help(text)
    }

    public static func actionButton(_ title: String, primary: Bool = false, action: @escaping @MainActor () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 12, weight: .semibold))
                .lineLimit(1).padding(.horizontal, 13).frame(minHeight: 30)
                .foregroundStyle(primary ? Color.black : .primary)
                .background(primary ? Color.mint : Color.primary.opacity(0.12), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    public static func progress(_ fraction: Double, label: String) -> some View {
        ProgressView(value: normalized(fraction)).progressViewStyle(.linear).tint(.mint).accessibilityLabel(label)
    }

    public static func compactRing(_ fraction: Double, label: String) -> some View {
        let value = normalized(fraction)
        return ZStack {
            Circle().stroke(.primary.opacity(0.22), lineWidth: 2.5)
            Circle().trim(from: 0, to: value)
                .stroke(Color.mint, style: .init(lineWidth: 2.5, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: 13, height: 13)
        .accessibilityElement(children: .ignore).accessibilityLabel(label)
        .accessibilityValue(value.formatted(.percent.precision(.fractionLength(0))))
    }

    private static func normalized(_ value: Double) -> Double {
        value.isFinite ? min(1, max(0, value)) : 0
    }
}
