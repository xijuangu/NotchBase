import Foundation

public enum ModuleSurface: Sendable { case card, indicator, notice, title }
public enum ModuleSide: Sendable { case left, right }

/// 仅提供当前模块的内容范围，单位为点。连续区域内两段共用 available。
public struct ModuleSpace: Equatable, Sendable {
    public let surface: ModuleSurface
    public let available: CGSize
    public let page: CGSize?
    public let side: ModuleSide?
    public let isSplit: Bool
    public let noticeID: UUID?

    public init(surface: ModuleSurface, available: CGSize, page: CGSize? = nil,
                side: ModuleSide? = nil, isSplit: Bool = false, noticeID: UUID? = nil) {
        self.surface = surface
        self.available = available
        self.page = page
        self.side = side
        self.isSplit = isSplit
        self.noticeID = noticeID
    }
}

/// 只填需要的尺寸，省略的维度沿用内容本身的大小。
public struct ModuleSize: Equatable, Sendable {
    public let width: CGFloat?
    public let height: CGFloat?

    public init(width: CGFloat? = nil, height: CGFloat? = nil) {
        self.width = width
        self.height = height
    }

    public var validated: Self {
        Self(width: width.flatMap { $0.isFinite && $0 > 0 ? $0 : nil },
             height: height.flatMap { $0.isFinite && $0 > 0 ? $0 : nil })
    }

    public var invalidFields: [String] {
        let safe = validated
        return [width != nil && safe.width == nil ? "width" : nil,
                height != nil && safe.height == nil ? "height" : nil].compactMap { $0 }
    }
}

public struct ModuleAllocation: Equatable, Sendable {
    public let space: ModuleSpace
    public let size: CGSize

    public init(space: ModuleSpace, size: CGSize) {
        self.space = space
        self.size = size
    }
}

/// 声明 moduleLayout。测量时只读取状态，分配后在自己的内容区内排版。
@MainActor
public protocol ModuleLayoutProviding: NotchModule {
    func idealSize(in space: ModuleSpace) -> ModuleSize
    func layoutDidChange(_ allocation: ModuleAllocation)
}

/// 预览和应用共用的紧凑区分配。空段保留原方向，且不占间距。
public struct ModuleCompactLayout: Equatable, Sendable {
    private let leading: ModuleAllocation?
    private let trailing: ModuleAllocation?
    public let size: CGSize
    public let spacing: CGFloat
    /// 连最小内容也无法并排时，每段都能在这一行依次完整播放。
    public let sequential: Bool
    public var left: CGSize? { leading?.size }
    public var right: CGSize? { trailing?.size }

    @MainActor
    public static func resolve(provider: (any ModuleLayoutProviding)?, surface: ModuleSurface, noticeID: UUID?,
                               available: CGSize, split: Bool = false, rightAvailable: CGSize? = nil,
                               left: CGSize?, right: CGSize?, spacing: CGFloat,
                               leftMinimum: CGFloat = 0, rightMinimum: CGFloat = 0) -> Self {
        allocate(surface: surface, noticeID: noticeID, available: available, split: split,
                 rightAvailable: rightAvailable, left: left, right: right, spacing: spacing,
                 leftMinimum: leftMinimum, rightMinimum: rightMinimum) { _ in provider }
    }

    @MainActor
    public static func indicators(left: (any ModuleLayoutProviding)?, right: (any ModuleLayoutProviding)?,
                                  available: CGSize, split: Bool, natural: CGSize, spacing: CGFloat) -> Self {
        let minimum = min(natural.width, floor(available.width / 2))
        return allocate(surface: .indicator, noticeID: nil, available: available, split: split,
                        rightAvailable: nil, left: natural, right: natural, spacing: spacing,
                        leftMinimum: minimum, rightMinimum: minimum) { $0 == .left ? left : right }
    }

    @MainActor
    private static func allocate(surface: ModuleSurface, noticeID: UUID?, available: CGSize, split: Bool,
                                 rightAvailable: CGSize?, left: CGSize?, right: CGSize?, spacing: CGFloat,
                                 leftMinimum: CGFloat, rightMinimum: CGFloat,
                                 provider: (ModuleSide) -> (any ModuleLayoutProviding)?) -> Self {
        func allocation(_ side: ModuleSide, _ natural: CGSize?, _ limit: CGSize, _ minimum: CGFloat) -> ModuleAllocation? {
            guard let natural else { return nil }
            let space = ModuleSpace(surface: surface, available: limit, side: side, isSplit: split, noticeID: noticeID)
            let ideal = provider(side)?.idealSize(in: space).validated
            // 通知保留可读行高。指示可以主动收成一个小图标。
            let height = max(ideal?.height ?? natural.height, surface == .indicator ? 0 : natural.height)
            return .init(space: space, size: CGSize(width: min(limit.width, max(minimum, ideal?.width ?? natural.width)),
                                                     height: min(limit.height, height)))
        }
        var a = allocation(.left, left, available, leftMinimum)
        var b = allocation(.right, right, split ? rightAvailable ?? available : available, rightMinimum)
        let paired = a != nil && b != nil && !split
        let extra = available.width - leftMinimum - rightMinimum
        let sequential = paired && extra < 0
        let gap = paired ? max(0, min(spacing, extra)) : 0
        if paired, !sequential, let l = a, let r = b {
            let room = available.width - gap
            let share = min(l.size.width, max(leftMinimum, floor(room / 2)))
            let w = min(r.size.width, max(rightMinimum, room - share))
            a = .init(space: l.space, size: CGSize(width: min(l.size.width, room - w), height: l.size.height))
            b = .init(space: r.space, size: CGSize(width: w, height: r.size.height))
        }
        let l = a?.size ?? .zero, r = b?.size ?? .zero
        let width = sequential ? max(l.width, r.width) : l.width + r.width + gap
        return .init(leading: a, trailing: b, size: CGSize(width: width, height: max(l.height, r.height)),
                     spacing: gap, sequential: sequential)
    }

    @MainActor
    public func deliver(to provider: (any ModuleLayoutProviding)?) {
        deliver(left: provider, right: provider)
    }

    @MainActor
    public func deliver(left: (any ModuleLayoutProviding)?, right: (any ModuleLayoutProviding)?) {
        if let leading { left?.layoutDidChange(leading) }
        if let trailing { right?.layoutDidChange(trailing) }
    }
}

/// 卡片由 SwiftUI 按底座实际分配的宽度排版。通知和标题仍按内容测量。
@MainActor
public protocol AdaptiveCardModule: ModuleLayoutProviding {
    var indicatorWidth: CGFloat { get }
}

public extension AdaptiveCardModule {
    var indicatorWidth: CGFloat { 86 }

    func idealSize(in space: ModuleSpace) -> ModuleSize {
        switch space.surface {
        case .card: ModuleSize(width: space.available.width)
        case .indicator: ModuleSize(width: indicatorWidth, height: 18)
        case .notice, .title: ModuleSize()
        }
    }

    func layoutDidChange(_ allocation: ModuleAllocation) {}
}
