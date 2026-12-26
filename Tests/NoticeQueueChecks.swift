import Foundation

@main
@MainActor
struct NoticeQueueChecks {
    static func main() {
        var time: TimeInterval = 0
        let queue = NoticeQueue(now: { time })
        let item = CompactNotice(right: .init(text: "构建完成"))
        let handle = queue.post(item, source: "demo.build")!
        precondition(queue.current?.notice == item && queue.current?.source == "demo.build")
        precondition(queue.current?.notice.left == nil && item.accessibilityLabel == "构建完成")
        time = 10
        queue.tick()
        precondition(queue.current?.id == handle.id && queue.remaining == nil)
        queue.readable(handle.id)
        time += 2
        queue.tick()
        precondition(queue.remaining == 1)
        time += 1
        queue.tick()
        precondition(queue.current == nil && !handle.cancel())
        precondition(queue.recent.map(\.id) == [handle.id] && queue.unreadCount == 1,
                     "展示结束后仍可从铃铛找到未读结果")
        let reminder = queue.post(.init(right: .init(value: "45%")), source: "demo.quota")!
        let timestamp = queue.recent.first?.date
        precondition(reminder.update(side: .right, value: "30%"))
        precondition(queue.recent.first?.item.notice.right?.value == "30%" && queue.recent.first?.date == timestamp)
        queue.markRead(handle.id)
        precondition(queue.unreadCount == 1 && queue.recent.first?.unread == true)
        precondition(queue.consume(reminder.id) && queue.unreadCount == 0 && queue.recent.count == 2)
        queue.remove(source: "demo.quota")
        precondition(queue.recent.map(\.id) == [handle.id])
        queue.clear()
        precondition(queue.recent.isEmpty)
        let burst = (1...55).map { queue.post(.init(left: .init(text: "第\($0)次完成")), source: "build")! }
        precondition(queue.unreadCount == 50 && queue.recent.map(\.id) == burst.suffix(50).reversed().map(\.id))
        queue.markAllRead()
        precondition(queue.unreadCount == 0 && queue.recent.count == 50)
        queue.clearRecent()
        precondition(queue.recent.isEmpty)
        for event in burst { precondition(queue.consume(event.id), "最近通知容量与播放队列相互独立") }
        var chimes = 0
        queue.onResultBurst = { chimes += 1 }
        let prepare = queue.post(item, source: "build", kind: .progress)!
        let short = queue.post(item, source: "build")!
        let later = queue.post(item, source: "second")!
        queue.readable(prepare.id)
        queue.consume(prepare.id)
        queue.setPaused(true, reason: "menu")
        queue.readable(short.id)
        precondition(chimes == 0)
        queue.setPaused(false, reason: "menu")
        queue.readable(short.id)
        queue.awaitReadability()
        queue.readable(short.id)
        queue.consume(short.id)
        queue.readable(later.id)
        queue.consume(later.id)
        precondition(chimes == 1, "一组连续可见结果只响一次")
        let freshBurst = queue.post(item, source: "build")!
        queue.readable(freshBurst.id)
        precondition(chimes == 2)
        queue.clear()
        let ordered = (0..<5).map { index in
            queue.post(item, source: index.isMultiple(of: 2) ? "demo.a" : "demo.b")!
        }
        for entry in ordered {
            precondition(queue.current?.id == entry.id)
            queue.readable(entry.id)
            time += 3
            queue.tick()
        }
        precondition(queue.current == nil)
        let pause = queue.post(item, source: "a")!
        queue.readable(pause.id)
        time += 1
        queue.setPaused(true, reason: "menu")
        queue.setPaused(true, reason: "drag")
        let second = queue.post(item, source: "b")!
        queue.setPaused(false, reason: "menu")
        time += 1200
        queue.tick()
        precondition(queue.isPaused && queue.remaining == nil && queue.elapsed == 1)
        queue.setPaused(false, reason: "drag")
        queue.readable(pause.id)
        precondition(queue.remaining == 2)
        time += 2
        queue.tick()
        precondition(queue.current?.id == second.id && queue.elapsed == 0)
        queue.consume(second.id)
        let old = queue.post(item, source: "a")!
        let waiting = queue.post(item, source: "b")!
        let cancel = queue.post(item, source: "c")!
        _ = queue.post(item, source: "a")
        queue.readable(old.id)
        precondition(cancel.cancel() && !cancel.cancel())
        queue.remove(source: "a")
        precondition(queue.current?.id == waiting.id && queue.remaining == nil && !old.cancel())
        let fresh = queue.post(item, source: "a")!
        queue.consume(waiting.id)
        precondition(queue.current?.id == fresh.id && !queue.consume(old.id))
        queue.clear()
        precondition(queue.current == nil && !fresh.cancel())
        let download = CompactNotice(left: .init(icon: .download, text: "下载"),
                                     right: .init(value: "68%", progress: 0.68))
        let job = queue.post(download, source: "download")!
        precondition(download.accessibilityLabel == "下载，68%")
        let timer = queue.post(.init(left: .init(icon: .timer, text: "专注结束")), source: "timer")!
        queue.readable(job.id)
        time += 2
        precondition(job.update(side: .right, value: "100%", progress: 1))
        precondition(queue.current?.notice.right?.value == "100%" && queue.remaining == 1)
        let done = queue.post(.init(left: .init(icon: .check, text: "下载完成")), source: "download")!
        for next in [timer, done] {
            time += 1
            queue.tick()
            precondition(queue.current?.id == next.id && !job.update(side: .right, value: "68%", progress: 0.68))
            queue.readable(next.id)
            time += 2
            queue.tick()
            precondition(queue.remaining == 1)
        }
        time += 1
        queue.tick()
        precondition(queue.current == nil)
        for invalid in [CompactNotice(), .init(left: .init(text: "  \n ")),
                        .init(right: .init(value: "NaN")), .init(right: .init(value: "∞")),
                        .init(right: .init(progress: -.infinity)), .init(right: .init(progress: 1.01)),
                        .init(left: .init(text: "错误", progress: .nan))] {
            precondition(queue.post(invalid, source: "invalid") == nil)
        }
        let start = queue.post(.init(left: .init(icon: .info)), source: "demo")!
        var changes = 0
        queue.onChange = { changes += 1 }
        let future = queue.post(download, source: "demo")!
        for i in 0...100 {
            precondition(future.update(side: .right, value: "\(i)%", progress: Double(i) / 100))
        }
        precondition(changes == 0 && queue.current?.notice.accessibilityLabel == "提示")
        precondition(!future.update(side: .right, progress: -1) && !future.update(side: .right, value: "无效"))
        precondition(!start.update(side: .right, progress: 0))
        queue.consume(start.id)
        precondition(changes == 1 && queue.current?.notice.right?.value == "100%")
        queue.readable(future.id)
        time += 3
        queue.tick()
        for _ in 1...1200 {
            time += 1
            precondition(!future.update(side: .right, progress: 1))
        }
        precondition(queue.current == nil)
        let failure = queue.post(.init(right: .init(icon: .warning, text: "  下载\n失败  ")), source: "demo")!
        precondition(queue.current?.notice.right?.text == "下载 失败")
        queue.readable(failure.id, duration: 7)
        time += 2
        queue.readable(failure.id)
        precondition(queue.remaining == 5)
        queue.clear()
        let reading = queue.post(item, source: "a")!
        queue.readable(reading.id, duration: 8)
        time += 1
        queue.setPaused(true, reason: "lock")
        queue.awaitReadability()
        queue.setPaused(false, reason: "lock")
        time += 10
        queue.tick()
        precondition(queue.current?.id == reading.id && queue.elapsed == 1 && queue.remaining == nil)
        queue.readable(reading.id)
        precondition(queue.remaining == 7)
        time += 2
        queue.awaitReadability()
        time += 10
        queue.readable(reading.id)
        precondition(queue.remaining == 5)
        queue.readable(reading.id, duration: 4.6)
        precondition(abs((queue.remaining ?? 0) - 1.6) < 0.001, "宽屏重新测量后只播剩余部分")
        queue.clear()
        var presentations = 0
        queue.onChange = { if queue.current != nil { presentations += 1 } }
        for i in 0..<5_000 {
            let ticket = queue.post(download, source: String(i % 5))!
            if i > 0 { precondition(ticket.update(side: .right, progress: 1)) }
        }
        for i in 0..<5_000 {
            guard let next = queue.current else { fatalError("missing notification") }
            precondition(next.source == String(i % 5) && (i == 0 || next.notice.right?.progress == 1))
            precondition(queue.consume(next.id))
        }
        precondition(queue.current == nil && presentations == 5_000)
        print("紧凑通知队列检查通过")
    }
}
