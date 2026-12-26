using NotchBase.Core;
using NotchBase.FocusTimer;

internal static class TimerCompletionChecks
{
    public static void Run(Action<bool, string> check)
    {
        long now = 0;
        var options = new Preferences();
        check(options.CompactNotices && !options.SystemNotificationEnabled(Workspace.Timer) && !options.ResultNoticeSound,
            "the timer defaults to silent compact notices only");
        var folder = Directory.CreateTempSubdirectory("nb-timer-");
        try
        {
            var store = new StateStore(folder.FullName);
            options.SetSystemNotification(Workspace.Timer, true);
            options.ResultNoticeSound = true;
            options.CompactNotices = false;
            options.SetNoticeEnabled(Workspace.Timer, false);
            store.Save(options);
            check(store.Load() is { CompactNotices: false, ResultNoticeSound: true } restored &&
                restored.SystemNotificationEnabled(Workspace.Timer) &&
                !restored.NoticeEnabled(Workspace.Timer), "an explicit system reminder survives restart independently of muting");
        }
        finally { folder.Delete(true); }
        var timer = new Countdown(() => now);
        timer.SetSeconds(30);
        timer.Start();
        now = 10_000;
        timer.Pause();
        now += 120_000;
        check(!timer.Tick() && timer.TakeCompletion() == null, "a paused timer never reports completion");
        timer.Start();
        now += 24 * 3600 * 1000;
        check(timer.Tick() && timer.TakeCompletion() is ("专注", 30) && timer.TakeCompletion() == null,
            "wake from suspend reports the actual focus round exactly once");
        timer.NextPhase();
        timer.SetSeconds(45);
        timer.Start();
        now += 45_000;
        timer.Pause();
        check(timer.TakeCompletion() is ("休息", 45) && timer.TakeCompletion() == null,
            "a pause coincident with expiry reports a single break completion");
        timer.Reset();
        check(timer.Rest && timer.Seconds == 45 && timer.TakeCompletion() == null,
            "reset retains phase and duration while retiring the previous round");
        timer.Start();
        now += 45_000;
        timer.Tick();
        check(timer.TakeCompletion() is ("休息", 45), "adjacent identical rounds are different events");
        timer.Reset();
        timer.Start();
        timer.Cancel();
        now += 45_000;
        check(!timer.Tick() && timer.TakeCompletion() == null, "cancellation prevents a stale completion");
    }
}
