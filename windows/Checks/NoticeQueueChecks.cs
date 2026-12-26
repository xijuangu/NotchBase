using NotchBase.SDK;
using NotchBase.Desktop;

internal static class NoticeQueueChecks
{
    public static void Run(Action<bool, string> check)
    {
        Delivery(check);
        RecentResults(check);
        ResultSound(check);
        ReturnSummary(check);
        InterruptedReturn(check);
        FilteredReturn(check);
        SeparateAbsences(check);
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
        check(queue.Remaining == 4000, "a short result lasts six seconds from first readable presentation");
        time += 4000;
        queue.Tick();
        check(queue.Current == null && !handle.Cancel(), "finished ticket cannot cancel");
        var ordered = Enumerable.Range(0, 5).Select(i => queue.Post(item, i % 2 == 0 ? "a" : "b")!).ToList();
        foreach (var entry in ordered)
        {
            check(queue.Current?.Id == entry.Id, "all five events play in arrival order");
            queue.Readable(entry.Id);
            time += 6000;
            queue.Tick();
        }
        check(queue.Current == null, "queue drains");
        var pause = queue.Post(item, "a")!;
        queue.Readable(pause.Id);
        time += 1000;
        queue.SetPaused(true, NoticePause.Menu);
        queue.SetPaused(true, NoticePause.Gesture);
        var second = queue.Post(item, "b")!;
        queue.SetPaused(false, NoticePause.Menu);
        time += 1_200_000;
        queue.Tick();
        check(queue.IsPaused && queue.Remaining == null && queue.Elapsed == 1000, "overlapping interruptions suspend playback");
        queue.SetPaused(false, NoticePause.Gesture);
        queue.Readable(pause.Id);
        check(queue.Remaining == 5000, "resume without resetting duration");
        time += 5000;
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
            time += 5000;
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
        queue.SetPaused(true, NoticePause.Lock);
        queue.AwaitReadability();
        queue.SetPaused(false, NoticePause.Lock);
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
        check(queue.Remaining == 3000, "a wider surface shortens only the unread part, respecting the result minimum");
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

    private static void Delivery(Action<bool, string> check)
    {
        var queue = new NoticeQueue();
        var message = new CompactNotice(Right: new(Text: "正在检查"));
        var explicitProgress = queue.Post(message, "author", NoticeKind.Progress)!;
        var legacyLeft = queue.Post(new(new(Progress: 0)), "legacy")!;
        var legacyRight = queue.Post(new(Right: new(Progress: 1)), "legacy")!;
        var result = queue.Post(new(new(Text: "检查完成", Progress: 1)), "author", NoticeKind.Result)!;
        var legacyText = queue.Post(new(new(Text: "已完成")), "legacy")!;
        foreach (var ticket in new[] { explicitProgress, legacyLeft, legacyRight })
            check(queue.Current?.Kind == NoticeKind.Progress && queue.Consume(ticket.Id), "progress may be text or a fraction on either side");
        foreach (var ticket in new[] { result, legacyText })
            check(queue.Current?.Kind == NoticeKind.Result && queue.Consume(ticket.Id), "an explicit result can include a fraction");
        check(queue.Post(message, "author", (NoticeKind)99) == null && queue.Current == null, "invalid kind cannot publish");
    }

    private static void RecentResults(Action<bool, string> check)
    {
        long elapsed = 0;
        var sent = new DateTimeOffset(2026, 12, 25, 15, 48, 0, TimeSpan.Zero);
        var queue = new NoticeQueue(() => elapsed, () => sent.AddMilliseconds(elapsed));
        var result = queue.Post(new(new(Text: "已生成", Value: "1 项")), "author")!;
        var progress = queue.Post(new(new(Text: "扫描中")), "other", NoticeKind.Progress)!;
        elapsed += 240;
        check(result.Update(NoticeSide.Left, "2 项") &&
            queue.Recent is [{ Source: "author", Unread: true, Message: "已生成，2 项" } only] &&
            only.Id == result.Id && only.PostedAt == sent, "one result retains its original arrival while the value changes");
        queue.Readable(result.Id);
        elapsed += 10000;
        queue.Tick();
        check(queue.Current?.Id == progress.Id && queue.Recent.Single().Unread && !result.Cancel(),
            "finishing playback leaves the result unread and expires the ticket");
        queue.Clear();
        check(queue.Recent.Count == 0, "disabling all notices releases the session history");
        var burst = Enumerable.Range(1, 54).Select(n => queue.Post(new(new(Text: $"完成 {n}")), "author")!).ToArray();
        check(queue.Recent.Count == 50 && queue.Recent[0].Id == burst[53].Id && queue.Recent[49].Id == burst[4].Id,
            "the bell retains the newest 50 results in reverse delivery order");
        foreach (var ticket in burst)
            check(queue.Consume(ticket.Id), "a limited history never truncates the waiting queue");
        check(!queue.Recent.Any(item => item.Unread), "opening a live result marks that one read");
        var first = queue.Post(new(new(Text: "完成 A")), "author")!;
        var second = queue.Post(new(new(Text: "完成 B")), "other")!;
        check(queue.OpenRecent(second.Id) && !queue.Recent[0].Unread && queue.Recent[1].Unread &&
            queue.Current?.Id == first.Id && !second.Cancel(), "opening a waiting result consumes only that event");
        queue.MarkRead(first.Id);
        check(!queue.Recent[1].Unread && queue.Current?.Id == first.Id, "marking does not consume live content");
        queue.Post(new(new(Text: "完成 C")), "other");
        queue.MarkAllRead();
        check(queue.UnreadCount == 0 && queue.Recent.Count == 50, "mark all preserves the results");
        queue.ClearRecent();
        check(queue.Recent.Count == 0 && !queue.OpenRecent(first.Id) && queue.Current?.Id == first.Id,
            "clear affects only recent results and invalidates stale row clicks");
        queue.Clear();
        var expired = queue.Post(new(new(Text: "完成 A")), "author")!;
        queue.Readable(expired.Id);
        elapsed += 10000;
        queue.Tick();
        var cancelled = queue.Post(new(new(Text: "完成 B")), "author")!;
        var survivor = queue.Post(new(new(Text: "完成 C")), "other")!;
        check(cancelled.Cancel() && !queue.OpenRecent(cancelled.Id) && queue.Recent.Count == 2,
            "withdrawing a live result also removes it from the bell");
        queue.Remove("author");
        check(queue.Recent.Single().Id == survivor.Id && !queue.OpenRecent(expired.Id),
            "muting or disabling the source retires even expired results");
    }

    private static void ResultSound(Action<bool, string> check)
    {
        int sounds = 0;
        long time = 0;
        var queue = new NoticeQueue(() => time, playSound: () => sounds++);
        var progress = queue.Post(new(new(Progress: .1)), "download")!;
        var first = queue.Post(new(new(Text: "已下载")), "download")!;
        var second = queue.Post(new(new(Text: "已生成")), "build")!;
        queue.Readable(progress.Id);
        time += 3000;
        queue.Tick();
        queue.SetPaused(true, NoticePause.FullScreen);
        queue.Readable(first.Id);
        queue.SetPaused(false, NoticePause.FullScreen);
        check(sounds == 0, "progress, waiting and paused results are silent");
        queue.Readable(first.Id);
        check(sounds == 1, "the first readable result sounds once");
        queue.AwaitReadability();
        queue.Readable(first.Id);
        queue.Consume(first.Id);
        queue.Readable(second.Id);
        check(sounds == 1, "reflow and consecutive results stay silent");
        time += 6000;
        queue.Tick();
        var next = queue.Post(new(new(Text: "已生成")), "build")!;
        queue.Readable(next.Id);
        check(sounds == 2, "a fresh burst sounds after the queue drains");
    }

    private static void ReturnSummary(Action<bool, string> check)
    {
        int sounds = 0;
        var queue = new NoticeQueue(playSound: () => sounds++);
        queue.SetLocked(true);
        var first = queue.Post(new(new(Text: "已完成")), "build")!;
        queue.DisplayChanged(0);
        var progress = queue.Post(new(new(Progress: .2)), "transfer")!;
        queue.SetLocked(false);
        var second = queue.Post(new(new(Text: "下载完成")), "transfer")!;
        check(queue.IsPaused && queue.Current == null && !progress.Update(NoticeSide.Left, progress: .3) &&
            queue.Recent.Count == 2 && sounds == 0, "unlocking with display off holds only results");
        queue.DisplayChanged(1);
        var summary = queue.Current!;
        check(!queue.IsPaused && summary.IsSummary && summary.Notice.AccessibilityLabel == "2 条新提醒" &&
            queue.Recent.Select(item => item.Id).SequenceEqual([second.Id, first.Id]) && sounds == 0,
            "one return summary waits for a readable surface without entering history");
        queue.Readable(summary.Id);
        queue.DisplayChanged(1);
        queue.Readable(summary.Id);
        check(sounds == 1 && queue.Consume(summary.Id) && queue.UnreadCount == 2 && queue.Current == null &&
            !first.Cancel() && !second.Cancel(), "opening a summary keeps both results unread without individual playback");
    }

    private static void InterruptedReturn(Action<bool, string> check)
    {
        long time = 0;
        int sounds = 0;
        var queue = new NoticeQueue(() => time, playSound: () => sounds++);
        queue.DisplayChanged(2);
        var first = queue.Post(new(new(Text: "已保存")), "first")!;
        queue.Readable(first.Id, 8400);
        time += 1800;
        check(queue.Remaining == 6600 && sounds == 1, "a dim display still shows ordinary events");
        queue.SetPaused(true, NoticePause.FullScreen);
        var waiting = queue.Post(new(new(Text: "已完成")), "second")!;
        queue.DisplayChanged(0);
        queue.SetLocked(true);
        queue.Post(new(new(Text: "已生成")), "away");
        queue.DisplayChanged(1);
        check(queue.IsAway && queue.IsPaused, "powering the display first still waits for unlock");
        queue.SetLocked(false);
        var summary = queue.Current!;
        queue.Readable(summary.Id);
        time += 50000;
        check(queue.IsPaused && !queue.IsAway && queue.Remaining == null && sounds == 1 &&
            summary.IsSummary && summary.Notice.AccessibilityLabel == "1 条新提醒", "fullscreen delays only the new summary");
        queue.SetPaused(false, NoticePause.FullScreen);
        queue.Readable(summary.Id);
        time += 6000;
        queue.Tick();
        check(queue.Current?.Id == first.Id && sounds == 2 && queue.Remaining == null,
            "a return summary gets its own sound before resuming the interrupted event");
        queue.Readable(first.Id);
        check(queue.Remaining == 6600 && queue.Consume(first.Id) && queue.Current?.Id == waiting.Id && sounds == 2,
            "the interrupted event keeps its read position and ordinary paused arrivals stay in order");
    }

    private static void FilteredReturn(Action<bool, string> check)
    {
        int sounds = 0;
        var queue = new NoticeQueue(playSound: () => sounds++);
        queue.SetLocked(true);
        var edited = queue.Post(new(new(Text: "文件", Value: "1 项")), "editor")!;
        var cancelled = queue.Post(new(new(Text: "已撤回")), "build")!;
        var read = queue.Post(new(new(Text: "已读")), "read")!;
        queue.Post(new(new(Text: "已停用")), "disabled");
        var muted = queue.Post(new(new(Text: "稍后静音")), "muted")!;
        check(edited.Update(NoticeSide.Left, "3 项") && cancelled.Cancel() && !cancelled.Cancel(),
            "authors can still update or retract a held result");
        queue.Remove("disabled");
        queue.MarkRead(read.Id);
        queue.SetPaused(true, NoticePause.Menu);
        queue.SetLocked(false);
        var summary = queue.Current!;
        check(summary.IsSummary && summary.Notice.AccessibilityLabel == "2 条新提醒" &&
            queue.Recent.Count == 3 && queue.Recent.Last().Message == "文件，3 项",
            "withdrawn, read, and disabled results do not enter the count");
        queue.Remove("muted");
        check(!muted.Cancel() && queue.Current?.Notice.AccessibilityLabel == "1 条新提醒",
            "muting a source while a menu is open updates the waiting summary");
        check(edited.Cancel() && queue.Current == null && queue.Recent.Single().Id == read.Id,
            "the last cancellation retires the summary");
        queue.SetPaused(false, NoticePause.Menu);
        check(sounds == 0, "no sound without a summary");
    }

    private static void SeparateAbsences(Action<bool, string> check)
    {
        int sounds = 0;
        var queue = new NoticeQueue(playSound: () => sounds++);
        queue.DisplayChanged(0);
        queue.DisplayChanged(2);
        check(!queue.IsAway && queue.Current == null && sounds == 0, "an empty return to a dim display is silent");
        queue.DisplayChanged(0);
        queue.Post(new(new(Text: "第一次")), "first");
        queue.DisplayChanged(1);
        var old = queue.Current!;
        queue.Readable(old.Id);
        queue.SetLocked(true);
        queue.Post(new(new(Text: "第二次")), "second");
        queue.SetLocked(false);
        var next = queue.Current!;
        check(!queue.Consume(old.Id) && next.Id != old.Id && next.Notice.AccessibilityLabel == "1 条新提醒" &&
            queue.UnreadCount == 2, "a new absence retires a previously shown summary without counting it again");
        queue.Readable(next.Id);
        queue.Consume(next.Id);
        check(sounds == 2 && queue.Current == null, "one summary and sound for each distinct absence");
        queue.SetLocked(true);
        for (int i = 1; i <= 55; ++i) queue.Post(new(new(Text: $"任务 {i}")), "batch");
        queue.SetLocked(false);
        check(queue.Current?.Notice.AccessibilityLabel == "50 条新提醒" && queue.Recent.Last().Message == "任务 6",
            "only retained unread results can be listed and counted");
        queue.MarkAllRead();
        check(queue.Current == null && sounds == 2, "marking all before playback withdraws the pending summary");
    }
}
