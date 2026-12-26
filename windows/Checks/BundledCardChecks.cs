using NotchBase.FocusTimer;
using NotchBase.QuickAccess;
using NotchBase.SystemMonitor;

internal static class BundledCardChecks
{
    public static void Run(Action<bool, string> check)
    {
        Monitor(check);
        Shortcuts(check);
        long now = 0;
        var timer = new Countdown(() => now);
        var settings = new Dictionary<string, string> { ["FocusSeconds"] = "90", ["RestSeconds"] = "15" };
        timer.Configure(settings.GetValueOrDefault);
        check(timer.Seconds == 90, "active timer reads the user's saved focus duration");
        timer.Select(true);
        check(!timer.ApplyShortcut(TimerStatus.Ready, false) && !timer.Busy,
            "a stale start action cannot start the newly selected phase");
        timer.Select(false);
        check(timer.ApplyShortcut(TimerStatus.Ready, false) && timer.Busy &&
            !timer.ApplyShortcut(TimerStatus.Ready, false), "a stale command cannot pause a new round");
        now += 12_345;
        timer.Pause();
        settings["FocusSeconds"] = "180";
        settings["RestSeconds"] = "75";
        timer.Configure(settings.GetValueOrDefault);
        check(timer.Milliseconds == 77_655 && timer.Busy, "editing defaults preserves the paused round and its fraction");
        timer.Start();
        now += 77_655;
        check(timer.Tick() && timer.TakeCompletion() is ("专注", 90) && timer.TakeCompletion() == null,
            "completion reports the original round once after editing defaults");
        timer.NextPhase();
        check(timer.Rest && timer.Seconds == 75, "the next phase sees edited defaults");
    }

    private static void Monitor(Action<bool, string> check)
    {
        var readings = new Queue<SystemReading>([
            new(new(100, 150, 50), [new(20, 80, 20), new(80, 90, 10)], 8_000, 6_000),
            new(new(150, 275, 125), [new(20, 130, 70), new(130, 165, 35)], 8_000, 4_000),
            new(new(600, 1000, 800), [new(500, 600, 400), new(100, 400, 400)], 8_000, 10_000),
            new(new(630, 1050, 850), [], 8_000, 800),
            new(new(640, 1090, 910), [new(510, 660, 440), new(130, 430, 420)], 8_000, 500)
        ]);
        var monitor = new Sampling(_ => readings.Dequeue());
        var first = monitor.Read(true);
        check(first is { Cpu: null, Cores.Length: 0, Memory: .25 },
            "the first visible reading shows memory without inventing CPU activity");
        check(first.BarValues(true).Length == 0,
            "warming up does not expose a fabricated zero in a CPU bar tooltip");
        var second = monitor.Read(true);
        check(second is { Cpu: .75, Cores: [1, .5], Memory: .5 },
            "the next reading reports total and per-core deltas");
        check(second.BarValues(true) is [1, .5] && second.BarValues(false) is [.75],
            "turning off per-core detail shows the aggregate reading");
        monitor.Suspend();
        check(monitor.Read(true) is { Cpu: null, Cores.Length: 0, Memory: 0 },
            "returning ignores CPU activity while hidden and clamps available memory");
        check(monitor.Read(false) is { Cpu: .7, Cores.Length: 0, Memory: .9 },
            "compact sampling retains the aggregate while dropping per-core detail");
        check(monitor.Read(true).BarValues(true) is [.9],
            "the aggregate stays visible until a new per-core baseline is available");
        var redraw = new Sampling(_ => new(new(10, 20, 10), [], 100, 30));
        redraw.Read(false);
        check(redraw.Read(true).Cpu == null, "a redraw at the same counter tick does not invent a zero CPU reading");
    }

    private static void Shortcuts(Action<bool, string> check)
    {
        const string one = @"C:\我的项目\工作\Readme.txt";
        const string two = @"D:\备份\Readme.txt";
        string deep = @"C:\" + string.Concat(Enumerable.Repeat(@"项目文件夹\", 900)) + new string('文', 45) + "🌟.md";
        string[] saved = [one];
        bool locked = false;
        var links = new ShortcutList(saved, values =>
        {
            if (locked) return false;
            saved = values.ToArray();
            return true;
        });
        check(links.Add([two, deep, one.ToUpperInvariant(), one]) &&
            saved.SequenceEqual([two, deep, one.ToUpperInvariant()]),
            "a multi-selection moves existing paths to the front once and preserves long paths");
        var next = new ShortcutList(saved, _ => false);
        check(next.Items.SequenceEqual(saved), "all paths survive restart even when their combined length exceeds 4096");
        var choices = new ShortcutList([one, two, deep, @"C:\添加文件夹…", @"D:\目录\🌟", @"C:\入口6", @"C:\入口7"], _ => true);
        var actions = choices.Actions();
        check(actions.Count == 6 && actions.Select(a => a.Title).Distinct().Count() == 6 &&
            actions.All(a => a.Title.Length is > 0 and <= 40 && a.Title != "添加文件夹…" && a.Id.Length <= 80),
            "six filenames remain distinct and leave room for both add commands");
        var unicode = new ShortcutList(["C:\\Cafe\u0301.txt", "C:\\\u3164", "C:\\\ufffd", @"C:\" + new string('x', 38) + "🌟🌟"], _ => true);
        check(unicode.Actions().Select(a => a.Title).SequenceEqual(["Cafe\u0301.txt", "入口", "入口 · 2", new string('x', 38) + "…"]),
            "menu labels retain combining accents and never split a surrogate pair or expose invisible names");
        string command = actions.Single(a => a.Path == two).Id;
        choices.Add([two]);
        check(choices.Actions().Single(a => a.Id == command).Path == two,
            "the menu command still opens its original file after a reorder");
        choices.Add([two.ToUpperInvariant()]);
        check(choices.Actions().Single(a => a.Path == two.ToUpperInvariant()).Id == command,
            "a reselected path keeps its menu identity across drive and filename case changes");
        choices.Remove(two);
        check(!choices.Actions().Any(a => a.Id == command), "removed paths do not transfer menu identities");
        locked = true;
        check(!links.Remove(two) && links.Items.SequenceEqual(saved),
            "a failed shortcut save leaves the original list intact");
        locked = false;
        check(links.Remove(two) && !saved.Contains(two), "removal can be retried when writes resume");
        check(!links.Remove(two) && links.Items.SequenceEqual(saved), "an out-of-date removal keeps later paths");
        check(links.Add([two]) && saved[0] == two, "an explicitly selected path can be added again");
        try { links.Add([one, @"\\fileserver\share"]); throw new Exception("accepted a mixed network selection"); }
        catch (InvalidDataException) { check(saved[0] == two, "a bad multi-selection cannot partially replace local entries"); }
    }
}
