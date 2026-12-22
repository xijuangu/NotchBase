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
