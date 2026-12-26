import AppKit
import SwiftUI

@MainActor
private final class Transfer: CompactNoticeProviding, ModuleLayoutProviding {
    let id = "transfer", title = "传输助手", icon = "arrow.down"
    var lastSpace: ModuleAllocation?
    func makeExpandedView() -> AnyView { AnyView(EmptyView()) }
    func connect(to host: any ModuleHost) {}
    func idealSize(in space: ModuleSpace) -> ModuleSize { .init(width: 180, height: 36) }
    func layoutDidChange(_ allocation: ModuleAllocation) { lastSpace = allocation }
}

/// 使用应用的原生文字度量和可控播放时间，检查每一帧可见的内容与目标。
@main
enum NoticePresentationChecks {
    @MainActor
    static func main() {
        let item = NoticeQueue.Item(id: UUID(), source: "build", notice: .init(right: .init(text: "构建完成")))
        let wing = NoticePresentation(item: item, sourceTitle: "构建状态", available: CGSize(width: 101, height: 21),
                                     split: true, title: false, reduced: false)
        precondition(wing.label == "构建状态，构建完成")
        precondition(wing.layout.left == nil && wing.layout.right!.width <= 101)
        precondition(wing.frame(at: 0).left == nil && wing.frame(at: 0).right?.text == "构建完成")
        precondition(wing.duration == 6 && !wing.animates, "短结果给足六秒阅读时间")
        let flat = NoticePresentation(item: item, sourceTitle: "构建状态", available: CGSize(width: 240, height: 21),
                                     split: false, title: false, reduced: false)
        precondition(flat.layout.size.width == flat.layout.right?.width && flat.layout.spacing == 0)
        precondition(flat.layout.size.width < 80 && flat.frame(at: 2.99).right?.text == "构建完成")
        let text = "NotchBase 的 Windows 安装包已经构建完成，可以开始测试了"
        let pair = NoticeQueue.Item(id: UUID(), source: "build",
                                    notice: .init(left: .init(text: text), right: .init(text: "请点开配置继续验证")))
        let long = NoticePresentation(item: pair, sourceTitle: "构建状态", available: CGSize(width: 101, height: 21),
                                     split: true, title: false, reduced: false)
        precondition(long.animates && long.duration > 5 && long.duration < 12)
        precondition(long.frame(at: 0.5).left?.offset == 0)
        precondition(long.frame(at: 1.5).left?.offset == 40 && long.frame(at: 1.5).right!.offset < 40)
        let last = long.frame(at: long.duration - 0.65).left!
        precondition(last.offset > 120 && last.offset + last.textWidth == last.naturalTextWidth)
        precondition(last.offset == long.frame(at: long.duration).left?.offset)
        let narrower = NoticePresentation(item: pair, sourceTitle: "构建状态", available: CGSize(width: 65, height: 21),
                                         split: true, title: false, reduced: false, continuing: long, elapsed: 1.5)
        precondition(narrower.frame(at: 1.5).left?.offset == 40 && narrower.duration > long.duration)
        precondition(narrower.frame(at: 2.5).left?.offset == 80)
        let wider = NoticePresentation(item: pair, sourceTitle: "构建状态", available: CGSize(width: 900, height: 21),
                                      split: true, title: false, reduced: false, continuing: long, elapsed: 5.6)
        precondition(!wider.animates && abs(wider.duration - 6.3) < 0.001, "换到宽屏时读完末尾再进入下一条")
        let mixed = "已完成 release e\u{301}cole，👨‍👩‍👧‍👦 和 🇨🇳 都要完整显示"
        let alert = NoticeQueue.Item(id: UUID(), source: "build", notice: .init(right: .init(text: mixed)))
        let still = NoticePresentation(item: alert, sourceTitle: "构建状态", available: CGSize(width: 58, height: 20),
                                       split: false, title: true, reduced: true)
        guard !still.animates, still.duration > 3 else {
            print("减弱动态效果时应分段播放")
            exit(1)
        }
        let fragments = stride(from: 0.1, to: still.duration, by: 1.6).map { still.frame(at: $0).right! }
        precondition(fragments.allSatisfy { $0.offset == 0 && $0.naturalTextWidth <= 58 })
        precondition(fragments.map(\.text).joined() == mixed && fragments.flatMap { Array($0.text) } == Array(mixed))
        let resumed = NoticePresentation(item: alert, sourceTitle: "构建状态", available: CGSize(width: 45, height: 20),
                                         split: true, title: false, reduced: true, continuing: still, elapsed: 1.8)
        let tail = stride(from: 1.9, to: resumed.duration, by: 1.6).map { resumed.frame(at: $0).right!.text }
        precondition(fragments[0].text + tail.joined() == mixed)
        let task = NoticeQueue.Item(id: UUID(), source: "transfer",
                                    notice: .init(left: .init(icon: .download, text: "下载中"),
                                                  right: .init(value: "9%", progress: 0.09)))
        var download = NoticePresentation(item: task, sourceTitle: "传输助手", available: CGSize(width: 101, height: 21),
                                           split: true, title: false, reduced: false)
        let before = download.frame(at: 0)
        precondition(before.left?.icon == .download && before.right?.progress == 0.09 && before.right?.value == "9%")
        let updated = task.notice.updating(side: .right, value: "100%", progress: 1)!
        download.item = .init(id: task.id, source: task.source, notice: updated)
        let after = download.frame(at: 2.3)
        precondition(after.right?.value == "100%" && after.right?.progress == 1 && download.duration == 3)
        precondition(before.right?.valueWidth == after.right?.valueWidth && before.right?.size == after.right?.size)
        let narrow = NoticePresentation(item: task, sourceTitle: "传输助手", available: CGSize(width: 70, height: 21),
                                        split: false, title: true, reduced: false)
        precondition(narrow.layout.sequential && narrow.frame(at: 0).left != nil && narrow.frame(at: 0).right == nil)
        precondition(narrow.frame(at: narrow.duration - 0.2).left == nil)
        precondition(narrow.frame(at: narrow.duration - 0.2).right?.value == "9%")
        let dense = NoticeQueue.Item(id: UUID(), source: "transfer",
            notice: .init(right: .init(icon: .download, text: "下载中", value: "1,280 MB/s", progress: 0.68)))
        let mixedRow = NoticePresentation(item: dense, sourceTitle: "传输助手", available: CGSize(width: 101, height: 21),
                                          split: true, title: false, reduced: true)
        let row = mixedRow.frame(at: 0).right!
        guard row.textWidth >= 14 && row.progressWidth == 12 && row.valueWidth > 0 else {
            print("图标、数值和进度同时出现时还应放下一个完整汉字")
            exit(1)
        }
        let module = Transfer()
        let queue = NoticeQueue(now: { 0 })
        let ticket = queue.post(.init(left: .init(text: "下载中")), source: module.id, kind: .progress)!
        let display = NoticeDisplay(queue: queue)
        defer { display.stop() }
        func show(ready: Bool = true) {
            display.update(module: module, title: false, compact: .init(width: 101, height: 21),
                           split: true, ready: ready, reduced: false)
        }
        show(ready: false)
        precondition(display.readingStarted == nil && queue.remaining == nil)
        show()
        let anchor = display.readingStarted
        precondition(anchor != nil && queue.remaining == 3)
        precondition(module.lastSpace?.space.noticeID == ticket.id && module.lastSpace?.space.side == .left)
        precondition(module.lastSpace?.size == CGSize(width: 101, height: 21))
        precondition(ticket.update(side: .left, value: "9%", progress: 0.09))
        show()
        let expanded = display.visible!.frame(at: 1).left!
        guard expanded.valueWidth > 0 && expanded.progressWidth > 0 else {
            print("纯文字事件首次收到进度时应保留进度和数值区域")
            exit(1)
        }
        precondition(queue.remaining == 3 && display.visible?.label == "传输助手，下载中，9%")
        precondition(ticket.update(side: .left, value: "100%", progress: 1))
        show()
        precondition(display.readingStarted == anchor && display.visible?.frame(at: 2).left?.value == "100%")
        precondition(display.visible?.frame(at: 2).left?.valueWidth == expanded.valueWidth)
        precondition(display.visible?.label == "传输助手，下载中，100%")
        precondition(ticket.cancel())
        let result = queue.post(.init(left: .init(text: "完成", value: "10")), source: module.id, kind: .result)!
        show()
        precondition(result.update(side: .left, value: "20"))
        show()
        precondition(display.visible?.label == "传输助手，完成，20", "再次聚焦应读出最新的结果数值")
        for reduced in [false, true] { resumeAfterSummary(reduced: reduced) }
        print("紧凑通知展示检查通过 · 刘海分侧、单段收窄、完整朗读、摘要后保留滚动或分页位置")
    }

    @MainActor
    private static func resumeAfterSummary(reduced: Bool) {
        let module = Transfer()
        var now: TimeInterval = 0
        let queue = NoticeQueue(now: { now })
        let display = NoticeDisplay(queue: queue)
        defer { display.stop() }
        func render() {
            display.update(module: queue.current?.isSummary == true ? nil : module,
                           title: false, compact: CGSize(width: 96, height: 21), split: false,
                           ready: true, reduced: reduced)
        }
        let text = "先看这里，再看第二部分，最后检查每一个字都接着上次的内容显示，没有从头播放。"
        let original = queue.post(.init(left: .init(text: text)), source: module.id)!
        render()
        precondition(display.takeAnnouncement() == "传输助手，" + text)
        precondition(display.takeAnnouncement() == nil)
        now = 3.5
        let line = display.visible!.frame(at: queue.elapsed).left!
        let remaining = queue.remaining!
        queue.setPaused(true, reason: .lock)
        render()
        queue.post(.init(left: .init(text: "下载完成")), source: module.id)
        queue.setPaused(true, reason: .menu)
        queue.setPaused(false, reason: .lock)
        render()
        precondition(display.takeAnnouncement() == nil)
        queue.setPaused(false, reason: .menu)
        render()
        precondition(display.visible?.item.isSummary == true)
        precondition(display.takeAnnouncement() == "离开期间，1 条新提醒")
        now += 6
        queue.tick()
        render()
        let resumed = display.visible!.frame(at: queue.elapsed).left!
        precondition(display.takeAnnouncement() == nil, "摘要后继续展示时应避免重复播报原通知")
        precondition(queue.current?.id == original.id && resumed.text == line.text && resumed.offset == line.offset,
                     "摘要结束后应从之前的滚动位置或当前分段继续")
        precondition(queue.remaining == remaining)
    }
}
