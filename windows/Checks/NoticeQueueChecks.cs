using NotchBase.SDK;
using NotchBase.Desktop;

internal static class NoticeQueueChecks
{
    public static void Run(Action<bool, string> check)
    {
        long time = 0;
        var queue = new NoticeQueue(() => time);
        var item = new CompactNotice(Right: new(Text: "构建完成"));
        var handle = queue.Post(item, "demo.build")!;
        check(queue.Current?.Notice == item && queue.Current.Source == "demo.build" &&
            item.Left == null && item.AccessibilityLabel == "构建完成", "right-hand text retains empty left");
        time = 10000;
        queue.Tick();
        check(queue.Current?.Id == handle.Id && queue.Remaining == null, "wait for readable surface");
        queue.Readable(handle.Id);
        time += 2000;
        queue.Tick();
        check(queue.Remaining == 1000, "three seconds from presentation");
        time += 1000;
        queue.Tick();
        check(queue.Current == null && !handle.Cancel(), "finished ticket cannot cancel");
        var ordered = Enumerable.Range(0, 5).Select(i => queue.Post(item, i % 2 == 0 ? "a" : "b")!).ToList();
        foreach (var entry in ordered)
        {
            check(queue.Current?.Id == entry.Id, "all five events play in arrival order");
            queue.Readable(entry.Id);
            time += 3000;
            queue.Tick();
        }
        check(queue.Current == null, "queue drains");
        var pause = queue.Post(item, "a")!;
        queue.Readable(pause.Id);
        time += 1000;
        queue.SetPaused(true, "menu");
        queue.SetPaused(true, "drag");
        var second = queue.Post(item, "b")!;
        queue.SetPaused(false, "menu");
        time += 1_200_000;
        queue.Tick();
        check(queue.IsPaused && queue.Remaining == null && queue.Elapsed == 1000, "overlapping interruptions suspend playback");
        queue.SetPaused(false, "drag");
        queue.Readable(pause.Id);
        check(queue.Remaining == 2000, "resume without resetting duration");
        time += 2000;
        queue.Tick();
        check(queue.Current?.Id == second.Id && queue.Elapsed == 0, "arrivals during pause wait for a full turn");
        queue.Consume(second.Id);
        var old = queue.Post(item, "a")!;
        var waiting = queue.Post(item, "b")!;
        var cancel = queue.Post(item, "c")!;
        queue.Post(item, "a");
        queue.Readable(old.Id);
        check(cancel.Cancel() && !cancel.Cancel(), "withdraw one waiting notice");
        queue.Remove("a");
        check(queue.Current?.Id == waiting.Id && queue.Remaining == null && !old.Cancel(), "revoke all items of disabled module");
        var fresh = queue.Post(item, "a")!;
        queue.Consume(waiting.Id);
        check(queue.Current?.Id == fresh.Id && !queue.Consume(old.Id), "late action cannot dismiss new activation");
        queue.Clear();
        check(queue.Current == null && !fresh.Cancel(), "cleared queue releases all tickets");
        var download = new CompactNotice(new(NoticeIcon.Download, "下载"), new(Value: "68%", Progress: .68));
        var job = queue.Post(download, "download")!;
        check(download.AccessibilityLabel == "下载，68%", "accessibility label says the value once");
        var timer = queue.Post(new(new(NoticeIcon.Timer, "专注结束")), "timer")!;
        queue.Readable(job.Id);
        time += 2000;
        check(job.Update(NoticeSide.Right, "100%", 1) && queue.Current?.Notice.Right?.Value == "100%" &&
            queue.Remaining == 1000, "progress update keeps remaining time");
        var done = queue.Post(new(new(NoticeIcon.Check, "下载完成")), "download")!;
        foreach (var next in new[] { timer, done })
        {
            time += 1000;
            queue.Tick();
            check(queue.Current?.Id == next.Id && !job.Update(NoticeSide.Right, "68%", .68), "separate timer and completion");
            queue.Readable(next.Id);
            time += 2000;
            queue.Tick();
            check(queue.Remaining == 1000, "each has full duration");
        }
        time += 1000;
        queue.Tick();
        check(queue.Current == null, "three separate notifications finish");
        foreach (var invalid in new CompactNotice[] { new(), new(new(Text: "  \n ")),
            new(new(Value: "NaN")), new(new(Value: "∞")), new(new(Progress: double.NegativeInfinity)),
            new(new(Progress: 1.01)), new(new(Text: "错误", Progress: double.NaN)), new(new((NoticeIcon)600)) })
            check(queue.Post(invalid, "invalid") == null, "ignore invalid input");
        var start = queue.Post(new(new(NoticeIcon.Info)), "demo")!;
        var changes = 0;
        queue.Changed += () => changes++;
        var future = queue.Post(download, "demo")!;
        for (int i = 0; i <= 100; i++)
            check(future.Update(NoticeSide.Right, i + "%", i / 100.0), "waiting progress");
        check(changes == 0 && queue.Current?.Notice.AccessibilityLabel == "提示", "quiet while waiting");
        check(!future.Update(NoticeSide.Right, progress: -1) && !future.Update(NoticeSide.Right, value: "无效") &&
            !start.Update(NoticeSide.Right, progress: 0), "reject invalid update");
        queue.Consume(start.Id);
        check(changes == 1 && queue.Current?.Notice.Right?.Value == "100%", "render only the latest progress");
        queue.Readable(future.Id);
        time += 3000;
        queue.Tick();
        for (int i = 0; i < 1200; i++)
        {
            time += 1000;
            check(!future.Update(NoticeSide.Right, progress: 1), "expired ticket");
        }
        check(queue.Current == null, "progress never restarts");
        var failure = queue.Post(new(Right: new(NoticeIcon.Warning, "  下载\n失败  ")), "demo")!;
        check(queue.Current?.Notice.Right?.Text == "下载 失败", "single line");
        queue.Readable(failure.Id, 7000);
        time += 2000;
        queue.Readable(failure.Id);
        check(queue.Remaining == 5000, "long messages finish");
        queue.Clear();
        var reading = queue.Post(item, "a")!;
        queue.Readable(reading.Id, 8000);
        time += 1000;
        queue.SetPaused(true, "lock");
        queue.AwaitReadability();
        queue.SetPaused(false, "lock");
        time += 10000;
        queue.Tick();
        check(queue.Current?.Id == reading.Id && queue.Elapsed == 1000 && queue.Remaining == null, "wait for visible surface");
        queue.Readable(reading.Id);
        check(queue.Remaining == 7000, "resume long message");
        time += 2000;
        queue.AwaitReadability();
        time += 10000;
        queue.Readable(reading.Id);
        check(queue.Remaining == 5000, "transitions preserve remaining duration");
        queue.Readable(reading.Id, 4600);
        check(queue.Remaining == 1600, "a wider surface shortens only the unread part");
        queue.Clear();
        var presentations = 0;
        queue.Changed += () => { if (queue.Current != null) presentations++; };
        for (int i = 0; i < 5_000; i++)
        {
            var ticket = queue.Post(download, (i % 5).ToString())!;
            if (i > 0) check(ticket.Update(NoticeSide.Right, progress: 1), "bulk progress update");
        }
        for (int i = 0; i < 5_000; i++)
        {
            var next = queue.Current!;
            if (next.Source != (i % 5).ToString() || i > 0 && next.Notice.Right?.Progress != 1 || !queue.Consume(next.Id))
                throw new InvalidOperationException("out-of-order notification");
        }
        check(queue.Current == null && presentations == 5_000, "only the current notice triggers a presentation");
        var staging = new NoticeQueue();
        var pending = staging.Post(download, "candidate")!;
        check(queue.Current == null && pending.Update(NoticeSide.Right, "90%", .9), "approval keeps startup posts private");
        var earlier = queue.Post(item, "active")!;
        staging.CommitTo(queue);
        check(staging.Current == null && queue.Current?.Id == earlier.Id, "approved items follow existing notices");
        queue.Consume(earlier.Id);
        check(queue.Current?.Id == pending.Id && queue.Current.Notice.Right?.Value == "90%" &&
            pending.Update(NoticeSide.Right, "100%", 1) && pending.Cancel(), "activation ticket remains valid after commit");
        var discarded = staging.Post(download, "candidate")!;
        staging.Clear();
        check(!discarded.Cancel() && queue.Current == null, "failed installation discards pending messages");
    }
}
