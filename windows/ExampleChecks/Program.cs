var now = DateTimeOffset.Parse("2026-12-20T09:00:00Z");
var timer = new FocusSession();
void Check(bool result, string name)
{
    if (!result) throw new InvalidOperationException(name);
}

Check(timer.Seconds == 1500 && timer.Progress == 1 && timer.Text == "25:00" && timer.NextUpdate(true) == null,
    "a fresh timer waits at 25 minutes");
timer.Reset(15);
timer.Toggle(now);
Check(timer.Text == "00:15" && timer.NextUpdate(true) == TimeSpan.FromSeconds(1) &&
    timer.NextUpdate(false) == TimeSpan.FromSeconds(15), "hide keeps just one deadline");
timer.Toggle(now.AddMilliseconds(1200));
Check(timer.Text == "00:14" && timer.NextUpdate(true) == null, "pausing preserves the partial second");
timer.Toggle(now.AddHours(1));
Check(timer.NextUpdate(true) == TimeSpan.FromMilliseconds(800) &&
    timer.NextUpdate(false) == TimeSpan.FromMilliseconds(13800), "resume keeps the precise remainder");
Check(!timer.Update(now.AddHours(1).AddMilliseconds(13799)) && timer.Text == "00:01",
    "the last millisecond still belongs to this round");
Check(timer.Update(now.AddDays(1)) && !timer.Update(now.AddDays(1)) &&
    timer.Text == "00:00" && timer.Progress == 0 && timer.NextUpdate(true) == null, "waking after expiry produces one completion");
timer.Reset(timer.Seconds);
Check(timer.Text == "00:15" && timer.NextUpdate(false) == null, "reset preserves the selected duration");
timer.Toggle(now);
timer.Reset(timer.Seconds);
Check(!timer.Update(now.AddHours(1)) && timer.Text == "00:15", "a retired deadline cannot finish a new session");
Console.WriteLine("PASS independent FocusLab clock, visibility and wake-up");

foreach (int size in Checklist.PageSizes)
    Check(Checklist.PageSize(Checklist.StoreSize(size)) == size, "each page size offered in settings reopens unchanged");
Check(Checklist.PageSize(null) == 2 && Checklist.PageSize("0") == 2 && Checklist.PageSize("4") == 4 &&
    Checklist.PageSize("6") == 6, "missing or unknown values use the default and old choices are preserved");

var empty = Checklist.Load([]);
var one = empty.Add("  整理照片\r\n\n\u2028 归还书籍 ")!;
var two = one.Add("预约场地")!;
Check(empty.Items.Length == 0 && one.Pages(2) == 1 && two.Pages(2) == 2 &&
    two.Items.Select(item => item.Text).SequenceEqual(["整理照片", "归还书籍", "预约场地"]) && two.Pages(4) == 1,
    "a text drop adds one item per non-empty line and uses the saved page size");
Check(empty.Add("相同\u2028相同")!.Mark(1, true).Items is [{ Done: false }, { Done: true }],
    "the same title on two lines keeps independent completion states");
var longest = new string('a', 198) + "🍀";
var full = empty.Add(string.Join('\n', Enumerable.Repeat(longest, 100)))!;
Check(full.Items.Length == 100 && full.Add("多余") == null && two.Add(" \r\n ") == null &&
    two.Add("有效\n" + longest + "x") == null && two.Items.Length == 3,
    "rejecting an oversized batch leaves the entire checklist intact");
var partial = two.Mark(2, true).Mark(0, true);
var done = partial.Mark(1, true);
var restored = Checklist.Load(done.Encode());
Check(!partial.FinishedOnce && done.FinishedOnce && restored.FinishedOnce &&
    restored.Remaining == 0 && restored.Mark(1, false).FinishedOnce &&
    !restored.Add("检查反馈")!.FinishedOnce,
    "the first finish survives reopening and unchecking until new tasks arrive");
var kept = Checklist.Load(partial.ClearDone().Encode());
Check(kept.Items is [{ Text: "归还书籍", Done: false }] && done.ClearDone().Encode().Length == 0,
    "clear removes completed rows across pages and releases the list when empty");
Console.WriteLine("PASS independent Pages checklist, limits, completion, cleanup and reopen");
