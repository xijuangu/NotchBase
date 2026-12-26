using System.Drawing;
using NotchBase.Core;

internal static class PanelChecks
{
    public static void Run(Action<bool, string> check)
    {
        IslandSelection(check);
        WidthPreference(check);
        foreach (double scale in new[] { 1d, 1.25, 1.5, 1.75, 2 })
        {
            double content(PanelWidth tier, double request, double work = 1920, double scroll = 0) =>
                new PageMeasurement(tier, Math.Ceiling(work * scale), scale, scroll).ContentWidth(request);
            check(content(PanelWidth.Standard, 560) == 356 && content(PanelWidth.Medium, 560) == 480 &&
                  content(PanelWidth.Wide, 560) == 560 && content(PanelWidth.Wide, 900) == 600 &&
                  content(PanelWidth.Wide, double.NaN) == 356 && content(PanelWidth.Wide, -10) == 356,
                  $"page requests respect the width tier and invalid values fall back at {scale:P0}");
            check(content(PanelWidth.Wide, 560, 482, 6) == 420 &&
                  content(PanelWidth.Wide, 0) == 356,
                  $"the scrollbar fits the work area at {scale:P0} and ordinary pages stay narrow");
        }
        NoticeSelection(check);
        ReadingTime(check);
        PointerWake(check);
        var screen = new Rectangle(2560, 0, 1920, 1040);
        var settings = new Rectangle(2869, 3, 868, 684);
        var button = new Rectangle(3640, 177, 68, 32);
        var normal = new Rectangle(3314, 0, 412, 648);
        var visible = PreviewLayout.Place(screen, normal, settings, button, 1);
        check(screen.Contains(visible) && !settings.IntersectsWith(visible) && visible.Size == normal.Size,
            "long preview leaves settings and its trigger clear on a second screen");
        check(PreviewLayout.Place(screen, normal, settings with { Y = 700 }, button, 1) == normal,
            "preview stays centered when the window is below it");
        foreach (var scale in new[] { 1d, 1.25, 1.5, 1.75, 2 })
        foreach (int width in new[] { 672, 1024, 1280, 1920 })
        {
            int Px(int dip) => (int)Math.Round(dip * scale);
            var work = new Rectangle(-Px(width), -240, Px(width), Px(900));
            var frame = new Rectangle(work.Left + Px((width - Math.Min(868, width)) / 2), -210,
                Px(Math.Min(868, width)), Px(684));
            var panel = new Rectangle(work.Left + (work.Width - Px(412)) / 2, work.Top, Px(412), Px(648));
            foreach (var trigger in new[] { new Rectangle(frame.Left + Px(205), -35, Px(72), Px(32)),
                         new Rectangle(frame.Right - Px(144), -35, Px(116), Px(32)) })
            {
                var slot = PreviewLayout.Place(work, panel, frame, trigger, scale);
                var chrome = new Rectangle(frame.Right - Px(144), frame.Top, Px(144), Px(110));
                check(work.Contains(slot) && slot.Width > 0 && slot.Width <= panel.Width &&
                    !trigger.IntersectsWith(slot) && !chrome.IntersectsWith(slot),
                    $"preview leaves trigger and upper-right commands reachable at {width} DIP and {scale:P0}");
            }
        }
    }

    private static void WidthPreference(Action<bool, string> check)
    {
        var folder = Directory.CreateTempSubdirectory("notchbase-sizing-");
        try
        {
            var disk = new StateStore(folder.FullName);
            File.WriteAllText(Path.Combine(folder.FullName, "settings.json"), """{"Pages":3}""");
            var options = disk.Load();
            check(options.PanelWidth == PanelWidth.Standard && options.Pages == 3,
                "existing profiles keep the standard width");
            foreach (var tier in Enum.GetValues<PanelWidth>())
            {
                options.PanelWidth = tier;
                disk.Save(options);
                options = disk.Load();
                check(options.PanelWidth == tier, $"restart preserves the {tier} panel width limit");
            }
        }
        finally { folder.Delete(true); }
    }

    private static void PointerWake(Action<bool, string> check)
    {
        var options = new Preferences();
        var edge = new EdgePolicy(options);
        var strip = EdgePolicy.TopEdge(new Rectangle(-1920, -600, 1920, 1080), 1.5);
        check(strip == new Rectangle(-1050, -600, 180, 5), "120 × 3 DIP top edge on a scaled monitor above the desktop");
        var top = new PointerSample("left", OnEdge: true, OnIsland: true);
        var tab = top with { OnEdge = false };
        var outside = tab with { OnIsland = false };
        check(edge.PassThrough && !edge.ClickableEdge && edge.Opacity(outside) == 70 && edge.Opacity(top) == 15,
            "the whole default island including the hot strip is passive and dims on crossing");
        check(!edge.Observe(tab, 0) && !edge.Observe(tab, 5000), "a tab underneath the island never starts the edge timer");
        check(!edge.Observe(top, 5001) && !edge.Observe(top, 5400) && edge.Observe(top, 5401),
            "opening needs 400 consecutive milliseconds at the very top");

        foreach (var (choice, click, dwell) in new[]
                 { (EdgeWake.Off, false, false), (EdgeWake.Dwell, false, true), (EdgeWake.Click, true, false), (EdgeWake.Both, true, true) })
        foreach (bool resident in new[] { false, true })
        {
            options.EdgeWake = choice;
            options.Island = resident;
            var policy = new EdgePolicy(options);
            check(policy.ClickableEdge == click && !policy.Observe(top, 0) && policy.Observe(top, 400) == dwell,
                $"{choice} works independently of visibility ({resident})");
        }
        options.Island = true;
        foreach (var wake in new[] { EdgeWake.Click, EdgeWake.Both })
        {
            options.EdgeWake = wake;
            check(edge.Opacity(outside) == 70 && edge.Opacity(tab) == 15 && edge.Opacity(top) == 100 &&
                edge.Opacity(tab) == 15 && edge.Opacity(outside) == 70, "only the clickable edge lights up the whole island");
            check(edge.Opacity(top with { Busy = true }) == 15 && edge.Opacity(top with { FullScreen = true }) == 15 &&
                edge.Opacity(top, edgeAvailable: false) == 15, "an unavailable strip never advertises a click");
        }
        options.PointerOpacity = 0;
        options.IslandOpacity = 45;
        check(edge.Opacity(tab) == 0 && edge.Opacity(top) == 100 && edge.Opacity(outside) == 45,
            "zero hover stays recoverable through a clickable edge");
        options.EdgeWake = EdgeWake.Off;
        check(edge.Opacity(top) == 0, "disabled edge uses normal hover opacity");
        options.Island = false;
        check(edge.Opacity(tab) == 0, "a temporary notification uses the same pass-through feedback when normally hidden");
        options.Island = true;
        options.PointerOpacity = 15;
        options.IslandOpacity = 70;
        options.ClickThrough = false;
        check(!edge.PassThrough && edge.Opacity(tab) == 100 && !edge.Observe(tab, 6000),
            "click navigation keeps opaque hover without opening");
        options.Hover = true;
        check(!edge.Observe(tab, 7000) && edge.Observe(tab, 7400) && edge.Opacity(tab) == 70,
            "the old whole-island hover remains available");
        options.ClickThrough = true;
        check(!edge.Observe(tab, 8000) && !edge.Observe(top, 9000),
            "a remembered hover switch cannot make a display-only island interactive");

        options.EdgeWake = EdgeWake.Both;
        foreach (var interrupted in new[] { top with { Click = true }, top with { Busy = true }, top with { FullScreen = true } })
        {
            var policy = new EdgePolicy(options);
            policy.Observe(top, 0);
            check(!policy.Observe(interrupted, 400) && !policy.Observe(top, 2000), "finish the underlying gesture first");
            check(!policy.Observe(tab, 2010) && !policy.Observe(top, 2050) && policy.Observe(top, 2450),
                "leaving the edge re-arms the island after a click, drag or fullscreen");
            policy.SuppressUntilExit();
            check(!policy.Observe(top, 5000), "manual collapse cannot bounce open");
        }
        var right = top with { Display = "right" };
        check(!edge.Observe(top, 10000) && !edge.Observe(right, 10400) && edge.Observe(right, 10800),
            "a new display needs a new dwell");
        edge.SuppressUntilExit();
        check(!edge.Observe(top, 10900) && !edge.Observe(top, 12500),
            "a shortcut collapse over another monitor still requires an exit");
        check(!edge.Observe(tab, 13000) && !edge.Observe(top, 13001) && edge.Observe(top, 13401),
            "leaving after a cross-display collapse starts a fresh dwell");
        check(!edge.CanReveal(false, false), "timers and module requests leave a passive island alone");
        options.ClickThrough = false;
        check(edge.CanReveal(false, false) && !edge.CanReveal(true, false) && !edge.CanReveal(false, true),
            "automatic reveals respect active gestures and fullscreen in interactive mode");
    }

    private static void ReadingTime(Action<bool, string> check)
    {
        static double Width(string text) => new System.Globalization.StringInfo(text).LengthInTextElements * 10;
        var shortLine = NoticeReading.Plan("安装成功", 40, Width, false);
        check(shortLine.Duration == 3000 && shortLine.At(2500).Offset == 0, "text that fits stays still for three seconds");
        // 220 DIP of text in a 100 DIP viewport. The 120 DIP overflow takes
        // 3 seconds to traverse, following the 500 ms lead and before a 700 ms tail.
        var line = NoticeReading.Plan("abcdefghijklmnopqrstuv", 100, Width, false);
        var fits = NoticeReading.Plan("abcdefghijklmnopqrstuv", 300, Width, false, line, 3200);
        check(fits.Duration == 3900, "when the rest fits, hold the final letters before moving on");
        check(line.Duration == 4200 && line.At(500).Offset == 0 && line.At(1500).Offset == 40 &&
            line.At(3500).Offset == 120 && line.At(4200).Offset == 120, "one smooth pass reaches the final character");
        const string mixed = "项👩🏽‍💻A\u0301目🇨🇳B";
        var pages = NoticeReading.Plan(mixed, 20, Width, true);
        check(pages.Duration == 4800 && pages.At(0).Text == "项👩🏽‍💻" && pages.At(1600).Text == "A\u0301目" &&
            pages.At(3200).Text == "🇨🇳B" && pages.At(4500).Offset == 0,
            "reduced motion preserves Chinese, accents, emoji sequences and flags across measured pages");
        var narrow = NoticeReading.Plan(mixed, 10, Width, true, pages, 2000);
        check(narrow.At(2000).Text == "A\u0301" && narrow.At(3600).Text == "目" &&
            narrow.At(6800).Text == "B" && narrow.Duration == 8400,
            "reflow continues from the current grapheme and leaves time for all remaining pages");
        var scrolling = NoticeReading.Plan("abcdefghijklmnopqrstuv", 75, Width, false, line, 1500);
        check(scrolling.At(1500).Offset == 40 && scrolling.Duration == 4825,
            "a narrower window preserves the current position and extends only the unread distance");
        var smaller = NoticeReading.Plan("abcdefghijklmnopqrstuv", 30, t => Width(t) / 2, true, line, 3500);
        check(smaller.At(3500).Text == "mnopqr" && smaller.At(5100).Text == "stuv",
            "reduced motion on a different display starts at the same visible character");
        var larger = NoticeReading.Plan("abcdefghijklmnopqrstuv", 200, t => Width(t) * 2, false, line, 1500);
        check(larger.At(1500).Offset == 80 && larger.At(5500).Offset == 240 && larger.Duration == 6200,
            "changing text metrics keeps the visible position and leaves time for the tail");
    }

    private static void NoticeSelection(Action<bool, string> check)
    {
        var folder = Directory.CreateTempSubdirectory("nb-notices-");
        try
        {
            const string source = "org.example.build";
            var path = Path.Combine(folder.FullName, "settings.json");
            File.WriteAllText(path, """{"Island":false,"IslandModules":["quick-access","focus-timer"],"Pages":4}""");
            var store = new StateStore(folder.FullName);
            var options = store.Load();
            check(options.CompactNotices && !options.ResultNoticeSound && options.NoticeEnabled(source) && options.NoticeEnabled(Workspace.Timer),
                "old profiles allow new notifications independently of normal island visibility");
            options.SetNoticeEnabled(source, false);
            options.CompactNotices = false;
            store.Save(options);
            options = store.Load();
            check(!options.CompactNotices && !options.NoticeEnabled(source) && options.NoticeEnabled(Workspace.Timer),
                "turning off all notices preserves each module preference across restart");
            options.CompactNotices = true;
            options.SetNoticeEnabled(Workspace.Timer, false);
            options.SetNoticeEnabled(source, true);
            store.Save(options);
            options = store.Load();
            check(options is { Island: false, Pages: 4, IslandModules: [Workspace.Links, Workspace.Timer] } &&
                !options.NoticeEnabled(Workspace.Timer) && options.NoticeEnabled(source),
                "unmuting one source keeps the other preferences and indicator selection");
            File.WriteAllText(path, """
                {"Pages":4,"ResultNoticeSound":"bad","MutedNoticeModules":["org.example.build",1,"system-monitor",null,"focus-timer"]}
                """);
            options = store.Load();
            check(options.Pages == 4 && !options.ResultNoticeSound && !options.NoticeEnabled(Workspace.Timer) && !options.NoticeEnabled(source),
                "a damaged mute entry leaves valid module preferences and pages intact");
        }
        finally { folder.Delete(true); }
    }

    private static void IslandSelection(Action<bool, string> check)
    {
        var options = new Preferences();
        var model = ModuleFixtures.Open(options);
        check(options.IslandModules is [] && model.IslandContent(ModuleFixtures.Priorities(false)) == (Workspace.Monitor, null)
            && model.IslandContent(ModuleFixtures.Priorities(true)) == (Workspace.Timer, null), "automatic island prioritizes active timer");
        model.SetEnabled(Workspace.Timer, false);
        check(model.IslandContent(ModuleFixtures.Priorities(true)) == (Workspace.Monitor, null), "automatic skips disabled timer");
        model.Remove(Workspace.Monitor);
        check(model.IslandContent(ModuleFixtures.Priorities(false)) == (null, null) && model.IslandContent(ModuleFixtures.Priorities(true)) == (null, null),
            "automatic shows brand with neither timer nor monitor");
        model.Restore(Workspace.Timer);
        model.Restore(Workspace.Monitor);
        options.IslandModules = [Workspace.Links, Workspace.Timer];
        check(model.IslandContent(ModuleFixtures.Priorities(false)) == (Workspace.Links, Workspace.Timer)
            && model.IslandContent(ModuleFixtures.Priorities(true)) == (Workspace.Links, Workspace.Timer), "manual order includes a ready timer");
        model.SetEnabled(Workspace.Links, false);
        check(model.IslandContent(ModuleFixtures.Priorities(false)) == (Workspace.Timer, null), "second selection can appear alone");
        model.Remove(Workspace.Timer);
        check(model.IslandContent(ModuleFixtures.Priorities(true)) == (null, null), "missing manual choices never substitute an unrelated monitor");
        model.Restore(Workspace.Timer);
        model.Restore(Workspace.Links);
        check(model.IslandContent(ModuleFixtures.Priorities(false)) == (Workspace.Links, Workspace.Timer), "restored modules resume in order");
        options.IslandModules = [Workspace.Monitor];
        check(model.IslandContent(ModuleFixtures.Priorities(true)) == (Workspace.Monitor, null), "single selection stays visible during a timer");

        options.IslandModules = [null!, "bad", Workspace.Timer, Workspace.Timer, Workspace.Monitor, Workspace.Links];
        check(options.IslandModules is [Workspace.Timer, Workspace.Monitor], "direct edits enforce two valid unique slots");
        options.IslandModules = null!;
        check(options.IslandModules is [] && model.IslandContent(ModuleFixtures.Priorities(false)) == (Workspace.Monitor, null),
            "clearing the selection returns to automatic");

        var folder = Directory.CreateTempSubdirectory("nb-island-");
        try
        {
            var store = new StateStore(folder.FullName);
            var personal = new ModuleInfo("org.example.local", "Example", "", "");
            var clock = CardFile.Read(Path.GetFullPath("Examples/SharedCards/WorldClock.notchmodule"));
            options.IslandModules = [clock.ModuleId, personal.Id];
            store.Save(options);
            var local = ModuleFixtures.Open(store.Load(), [personal]);
            check(local.IslandContent(ModuleFixtures.Priorities(true)) == (personal.Id, null), "missing shared card retains personal selection");
            local.Install(local.Preview(clock), store);
            check(local.IslandContent(ModuleFixtures.Priorities(false)) == (clock.ModuleId, personal.Id), "installed card resumes in the first slot");
            var standard = ModuleFixtures.Open(store.Load());
            check(standard.IslandContent(ModuleFixtures.Priorities(false)) == (clock.ModuleId, null), "standard build skips unavailable personal module");
            standard.Change(clock.ModuleId, null, store);
            check(standard.IslandContent(ModuleFixtures.Priorities(true)) == (null, null), "removed card leaves no automatic fallback");
            local = ModuleFixtures.Open(store.Load(), [personal]);
            local.Install(local.Preview(clock), store);
            check(local.IslandContent(ModuleFixtures.Priorities(false)) == (clock.ModuleId, personal.Id), "reinstallation restores both saved slots");

            var path = Path.Combine(folder.FullName, "settings.json");
            foreach (string bad in new[] { "null", "42", "\"invalid\"", "{\"data\":[]}", "[null, \"file-shelf\"]" })
            {
                File.WriteAllText(path, "{\"Pages\":3,\"IslandModules\":" + bad + "}");
                check(store.Load() is { Pages: 3, IslandModules: [] }, "invalid island selection leaves other settings available");
            }
            File.WriteAllText(path, """
                {"IslandModules":[null, 5, ["system-monitor"], {"bad":true}, "", "shared.a", "bad ID",
                    "quick-access","quick-access","focus-timer","system-monitor"],"Pages":4}
                """);
            check(store.Load() is { Pages: 4, IslandModules: [Workspace.Links, Workspace.Timer] },
                "keep the first two unique valid module IDs from a damaged selection");
            File.WriteAllText(path, """{"IslandModules":["\ud800","system-monitor"],"Pages":3}""");
            check(store.Load() is { Pages: 3, IslandModules: [Workspace.Monitor] },
                "invalid UTF-16 in one slot preserves the other and unrelated settings");
            var maxId = new string('a', 60) + "." + new string('b', 19);
            var full = "shared." + maxId;
            var choices = new Preferences { IslandModules = [null!, full + "x", maxId + "x", full, maxId, Workspace.Timer] };
            check(ModuleFixtures.Open(choices).Settings.IslandModules.SequenceEqual([full, maxId]),
                "longest shared and personal IDs survive without truncation");
        }
        finally { folder.Delete(true); }
    }
}
