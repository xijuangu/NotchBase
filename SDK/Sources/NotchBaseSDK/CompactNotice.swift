import Foundation

/// 通过 connect(to:) 取得发送入口。请在模块清单中声明 compactNotices。
@MainActor
public protocol CompactNoticeProviding: HostedModule {}

@MainActor
public protocol CompactNoticeHost: AnyObject {
    /// 返回本次事件的句柄。模块停用、提醒关闭或内容无效时返回 nil。
    @discardableResult func post(_ notice: CompactNotice) -> (any CompactNoticeTicket)?
}

/// 进度只短暂显示。结果还会出现在本次运行的「最近通知」中。
public enum NoticeKind: Sendable, Equatable {
    case progress, result
}

/// 从 2.9.0 开始，可在同一个 compactNotices 入口明确区分过程与结果。
/// 例如用 progress 发送「正在校验」，用 result 发送「下载完成 · 100%」。
@MainActor
public protocol CompactNoticeDelivery: CompactNoticeHost {
    @discardableResult func post(_ notice: CompactNotice, kind: NoticeKind) -> (any CompactNoticeTicket)?
}

@MainActor
public protocol CompactNoticeTicket: AnyObject {
    var id: UUID { get }
    /// 只更新已有段中的数值或进度。已播完或已撤回时返回 false。
    @discardableResult func update(side: NoticeSide, value: String?, progress: Double?) -> Bool
    @discardableResult func cancel() -> Bool
}

public extension CompactNoticeTicket {
    @discardableResult
    func update(side: NoticeSide, value: String) -> Bool { update(side: side, value: value, progress: nil) }
    @discardableResult
    func update(side: NoticeSide, progress: Double) -> Bool { update(side: side, value: nil, progress: progress) }
}

public typealias NoticeSide = ModuleSide

public enum NoticeIcon: Sendable {
    case download, check, warning, timer, info

    public var symbolName: String {
        switch self {
        case .download: "arrow.down.circle"
        case .check: "checkmark.circle"
        case .warning: "exclamationmark.triangle"
        case .timer: "timer"
        case .info: "info.circle"
        }
    }

    public var label: String {
        switch self {
        case .download: "下载"
        case .check: "完成"
        case .warning: "警告"
        case .timer: "计时"
        case .info: "提示"
        }
    }
}

public struct NoticeSegment: Equatable, Sendable {
    public let icon: NoticeIcon?
    public let text: String?
    public let value: String?
    public let progress: Double?

    public init(icon: NoticeIcon? = nil, text: String? = nil, value: String? = nil, progress: Double? = nil) {
        self.icon = icon
        let line = text?.split(whereSeparator: { $0.isNewline || $0 == "\t" })
            .joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        self.text = line?.isEmpty == true ? nil : line
        self.value = value?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.progress = progress
    }

    fileprivate var valid: Bool {
        if let progress, !(0...1).contains(progress) { return false }
        if let value, value.count > 12 || !value.contains(where: \.isWholeNumber) ||
            value.contains(where: \.isNewline) || value.contains("\t") { return false }
        return icon != nil || text != nil || value != nil || progress != nil
    }

    fileprivate var label: String {
        let percent = progress.flatMap { (0...1).contains($0) ? "\(Int(($0 * 100).rounded()))%" : nil }
        let name = text ?? icon?.label
        return [name, value, value == percent ? nil : percent].compactMap { $0 }.joined(separator: "，")
    }
}

public struct CompactNotice: Equatable, Sendable {
    public let left: NoticeSegment?
    public let right: NoticeSegment?

    public init(left: NoticeSegment? = nil, right: NoticeSegment? = nil) {
        self.left = left
        self.right = right
    }

    /// 原有 post 调用按首次发送时是否提供进度值分类，后续刷新沿用同一条提醒。
    public var inferredKind: NoticeKind {
        left?.progress != nil || right?.progress != nil ? .progress : .result
    }

    public var accessibilityLabel: String {
        [left?.label, right?.label].compactMap { $0 }.joined(separator: "，")
    }

    public var isValid: Bool {
        (left != nil || right != nil) && left?.valid != false && right?.valid != false
    }

    public func updating(side: NoticeSide, value: String?, progress: Double?) -> Self? {
        guard let segment = side == .left ? left : right, value != nil || progress != nil else { return nil }
        let changed = NoticeSegment(icon: segment.icon, text: segment.text, value: value ?? segment.value,
                                    progress: progress ?? segment.progress)
        guard changed.valid else { return nil }
        return Self(left: side == .left ? changed : left, right: side == .right ? changed : right)
    }
}
