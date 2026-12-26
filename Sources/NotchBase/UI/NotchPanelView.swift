import SwiftUI
#if canImport(NotchBaseSDK)
import NotchBaseSDK
#endif

struct NotchPanelView: View {
    @ObservedObject var registry: ModuleRegistry
    @ObservedObject var pageLayout: PageLayout
    @ObservedObject var session: PanelSession
    let notices: NoticeDisplay
    @ObservedObject var settings: AppSettings
    let onCompactPress: (CompactSide) -> Void
    let onOpenSettings: () -> Void
    let onCollapse: () -> Void
    let onResize: () -> Void

    @Environment(\.islandMotion) private var motion
    @Namespace private var pageIndicator
    @State private var pageHeights: [Int: CGFloat] = [:]
    @State private var lastReveal: PanelSession.RevealRequest?
    private var currentPage: Int { pageLayout.currentPage }
    private var modules: [any NotchModule] {
        pageLayout.visibleModules(in: registry)
    }

    var body: some View {
        VStack(spacing: 0) {
            if session.floatingCompact {
                CompactNoticeSlot(display: notices) {
                    HStack(spacing: 0) {
                        CompactSlotView(registry: registry, settings: settings, side: .leading, session: session, onPress: onCompactPress)
                        Color.white.opacity(0.22).frame(width: 1, height: 14)
                        CompactSlotView(registry: registry, settings: settings, side: .trailing, session: session, onPress: onCompactPress)
                    }
                }
            } else {
                expanded
            }
        }
        // 连同悬浮窗口内边距一起覆盖，圆角和外侧阴影仍由窗口库处理。
        .background { Color.black.padding(-ScreenGeometry.floatingInset) }
        .animation(motion.conversion, value: session.floatingCompact)
        .environment(\.colorScheme, .dark)
        .onGeometryChange(for: CGSize.self, of: \.size) { _ in onResize() }
    }

    private var expanded: some View {
        let page = currentPage
        let cardHeight = pageHeights[page]
        let viewport = max(1, session.contentLimit - (session.showsResultBanner ? NoticeDisplay.bannerHeight + 10 : 0))
        let scrolling = (cardHeight ?? 0) > viewport
        let bar = scrolling && NSScroller.preferredScrollerStyle == .legacy
            ? NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy) : 0
        let measurement = PageMeasurement(modules: modules, tier: settings.panelWidth,
                                          available: CGSize(width: session.cardWidthLimit, height: session.contentLimit),
                                          scrollbar: bar)
        let scrollingCards = ScrollViewReader { reader in
            ScrollView {
                cards(measurement)
                    .fixedSize(horizontal: false, vertical: true)
                    .onGeometryChange(for: CGFloat.self, of: \.size.height) { height in
                        // 横扫时离场的旧页面也会测量，不能再覆盖当前页面的高度。
                        if page == pageLayout.currentPage { pageHeights[page] = height }
                    }
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(height: min(cardHeight ?? viewport, viewport))
            .onChange(of: session.revealRequest, initial: true) {
                // 页高来回跨过滚动阈值时，尊重用户在上次定位后的手动滚动。
                guard let request = session.revealRequest, request != lastReveal,
                      page == pageLayout.currentPage, modules.contains(where: { $0.id == request.moduleID }) else { return }
                lastReveal = request
                reader.scrollTo(request.moduleID, anchor: .top)
            }
        }
        // 随附卡片在独立窗口编辑。短页直接绘制，避免监控条每次变化都经过滚动容器。
        // 外装与自适应卡片保留同一容器，重排时保留焦点、滚动位置和投放目标。
        let simplePage = NSScroller.preferredScrollerStyle == .overlay &&
            modules.allSatisfy { registry.isBundled($0) && !($0 is any ModuleLayoutProviding) }
        return VStack(alignment: .leading, spacing: 10) {
            header
                .onGeometryChange(for: CGFloat.self, of: \.size.width) { notices.bannerWidth = $0 }
            if session.showsResultBanner {
                ResultBanner(display: notices)
                    .frame(height: NoticeDisplay.bannerHeight)
            }
            Group {
                if session.showsRecent {
                    RecentNoticesView(queue: notices.queue, registry: registry,
                                      height: session.contentLimit, open: notices.openRecord)
                } else if simplePage {
                    ViewThatFits(in: .vertical) {
                        cards(measurement).fixedSize(horizontal: false, vertical: true)
                        scrollingCards
                    }
                } else {
                    scrollingCards
                }
            }
            .frame(maxHeight: viewport, alignment: .top)
            .id(currentPage)
            .animateChange(.layout, for: modules.map(\.id))
            .transition(motion.pageTransition)
            .animation(motion.page, value: currentPage)
        }
        .frame(width: measurement.frameWidth, alignment: .leading)
        // 只插值面板外沿。标题和内容分别做高度动画会在长页产生小数偏移，令滚动位置漂移。
        .modifier(IslandContentHeight(motion: motion))
        .fixedSize(horizontal: false, vertical: true)
        .foregroundStyle(.white)
        .environmentObject(session)
        .overlay { if !session.showsRecent { PanelFileDrop(session: session) } }
        .contentShape(Rectangle())
    }

    private var header: some View {
        HStack(spacing: 6) {
            if session.showsRecent {
                IconButton(systemName: "chevron.left", accessibilityLabel: "返回面板", action: notices.toggleRecent)
                Text("最近通知").font(.system(size: 13, weight: .semibold))
                Spacer(minLength: 0)
            } else {
                NoticeTitle(display: notices)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if pageLayout.pageCount > 1 {
                    pageStrip.animation(motion.page, value: currentPage)
                }
            }
            HStack(spacing: 6) {
                if !session.showsRecent {
                    NoticeBell(queue: notices.queue, action: notices.toggleRecent)
                }
                IconButton(systemName: session.isPinned ? "pin.fill" : "pin",
                           accessibilityLabel: session.isPinned ? "取消固定" : "固定面板",
                           active: session.isPinned) { session.isPinned.toggle() }
                IconButton(systemName: "gearshape", accessibilityLabel: "设置", action: onOpenSettings)
                IconButton(systemName: "chevron.up", accessibilityLabel: "收起面板", action: onCollapse)
            }
            .frame(maxWidth: pageLayout.pageCount > 1 && !session.showsRecent ? .infinity : nil, alignment: .trailing)
        }
    }

    private var pageStrip: some View {
        HStack(spacing: 0) {
            ForEach(0..<pageLayout.pageCount, id: \.self) { index in
                let selected = index == currentPage
                Button { pageLayout.setCurrentPage(index) } label: {
                    Circle()
                        .fill(.white.opacity(selected ? 0 : 0.38))
                        .frame(width: 5, height: 5)
                        .overlay {
                            if selected {
                                Capsule().fill(.mint).frame(width: 14, height: 5)
                                    .matchedGeometryEffect(id: "selection", in: pageIndicator)
                            }
                        }
                        .frame(width: 21, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(IslandPressStyle())
                .help("第 \(index + 1) 页")
                .accessibilityLabel("第 \(index + 1) 页")
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }

    @ViewBuilder
    private func cards(_ measurement: PageMeasurement) -> some View {
        if modules.isEmpty {
            EmptyStateView(hasOtherPages: !registry.enabledModules.isEmpty,
                           hasRegisteredModules: !registry.modules.isEmpty || !registry.removedBundles.isEmpty, onOpenSettings: onOpenSettings)
        } else {
            VStack(spacing: 8) {
                ForEach(modules, id: \.id) { module in
                    ModuleCardView(module: module, registry: registry, session: session, measurement: measurement)
                        // 同一实例快速停用再启用，也需要重新绑定卡片操作。
                        .id(registry.activationIDs[module.id])
                        .onGeometryChange(for: Bool.self) { geometry in
                            guard let viewport = geometry.bounds(of: .scrollView) else { return true }
                            return viewport.maxY > 0 && viewport.minY < geometry.size.height
                        } action: { visible in
                            session.cardVisibility(module.id, visible)
                        }
                        .id(module.id)
                }
            }
        }
    }
}

/// 只插值卡片容器的可见高度。模块按自己的自然尺寸布局，采样、按钮等内部更新不继承动画。
private struct IslandContentHeight: ViewModifier {
    let motion: IslandMotion
    @State private var height: CGFloat?

    func body(content: Content) -> some View {
        content
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self, of: \.size.height) { next in
                guard next > 0, height != next else { return }
                withAnimation(height == nil ? nil : motion.resize) { height = next }
            }
            .frame(height: height, alignment: .top)
            .clipped()
    }
}

/// 原有紧凑指示在队列清空后按当前设置重新构建。物理刘海保留两个等宽容器。
struct CompactNoticeSlot<Fallback: View>: View {
    @ObservedObject var display: NoticeDisplay
    var side: CompactSide?
    @ViewBuilder var fallback: () -> Fallback

    var body: some View {
        if let row = display.visible, !row.title, row.item.kind == .result, side == nil {
            CompactNoticeView(display: display, presentation: row, prominent: true)
        } else if let presentation = display.visible, !presentation.title, presentation.item.kind == .progress {
            CompactNoticeView(display: display, presentation: presentation, side: side.map { $0 == .leading ? .left : .right })
                .frame(height: side == nil ? 36 - ScreenGeometry.floatingInset * 2 : nil)
        } else {
            fallback()
                .frame(height: side == nil ? 36 - ScreenGeometry.floatingInset * 2 : nil)
                .overlay(alignment: .trailing) {
                    if side != .leading { CompactUnread(queue: display.queue) }
                }
        }
    }
}

private struct CompactUnread: View {
    @ObservedObject var queue: NoticeQueue

    var body: some View {
        if queue.unreadCount > 0 { UnreadDot().offset(x: 3, y: -6) }
    }
}

private struct ResultBanner: View {
    @ObservedObject var display: NoticeDisplay

    var body: some View {
        if let row = display.visible, row.title, row.item.kind == .result {
            CompactNoticeView(display: display, presentation: row, prominent: true)
        }
    }
}

/// 进度只使用品牌和分页之间已有的空间，结果在标题下方独立呈现。
struct NoticeTitle: View {
    @ObservedObject var display: NoticeDisplay

    var body: some View {
        let active = display.visible?.title == true && display.visible?.item.kind == .progress
        HStack(spacing: 6) {
            NotchMark(width: 16, height: 5)
            Text("NotchBase").font(.system(size: 13, weight: .semibold, design: .rounded)).lineLimit(1)
            Spacer(minLength: 0)
        }
        .opacity(active ? 0 : 1)
        .accessibilityHidden(active)
        .frame(height: 24)
        .onGeometryChange(for: CGSize.self, of: \.size) { display.titleSize = $0 }
        .overlay(alignment: .leading) {
            if let presentation = display.visible, active {
                CompactNoticeView(display: display, presentation: presentation)
            }
        }
    }
}
