using System.Drawing;
using NotchBase.Core;

internal static class PanelChecks
{
    public static void Run(Action<bool, string> check)
    {
        IslandSelection(check);
        var hold = new EdgeInput(true, true, false, false, false, true, false, false);
        check(EdgePolicy.Decide(hold with { Captured = true }) == EdgeAction.None, "compact press keeps its capture");
        check(EdgePolicy.Decide(hold with { Captured = true, Holding = false, Dwelled = true }) == EdgeAction.None,
            "pending mouse-up cannot trigger a hover instead of the button");
        check(EdgePolicy.Decide(hold with { Dwelled = true }) == EdgeAction.None, "drag over compact island stays native after dwell");
        check(EdgePolicy.Decide(hold with { MovingWindow = true }) == EdgeAction.None, "window drag remains native");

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

    private static void IslandSelection(Action<bool, string> check)
    {
        var options = new Preferences();
        var model = new Workspace(options);
        check(options.IslandModules is [] && model.IslandContent(false) == (Workspace.Monitor, null)
            && model.IslandContent(true) == (Workspace.Timer, null), "automatic island prioritizes active timer");
        model.SetEnabled(Workspace.Timer, false);
        check(model.IslandContent(true) == (Workspace.Monitor, null), "automatic skips disabled timer");
        model.Remove(Workspace.Monitor);
        check(model.IslandContent(false) == (null, null) && model.IslandContent(true) == (null, null),
            "automatic shows brand with neither timer nor monitor");
        model.Restore(Workspace.Timer);
        model.Restore(Workspace.Monitor);
        options.IslandModules = [Workspace.Links, Workspace.Timer];
        check(model.IslandContent(false) == (Workspace.Links, Workspace.Timer)
            && model.IslandContent(true) == (Workspace.Links, Workspace.Timer), "manual order includes a ready timer");
        model.SetEnabled(Workspace.Links, false);
        check(model.IslandContent(false) == (Workspace.Timer, null), "second selection can appear alone");
        model.Remove(Workspace.Timer);
        check(model.IslandContent(true) == (null, null), "missing manual choices never substitute an unrelated monitor");
        model.Restore(Workspace.Timer);
        model.Restore(Workspace.Links);
        check(model.IslandContent(false) == (Workspace.Links, Workspace.Timer), "restored modules resume in order");
        options.IslandModules = [Workspace.Monitor];
        check(model.IslandContent(true) == (Workspace.Monitor, null), "single selection stays visible during a timer");

        options.IslandModules = [null!, "bad", Workspace.Timer, Workspace.Timer, Workspace.Monitor, Workspace.Links];
        check(options.IslandModules is [Workspace.Timer, Workspace.Monitor], "direct edits enforce two valid unique slots");
        options.IslandModules = null!;
        check(options.IslandModules is [] && model.IslandContent(false) == (Workspace.Monitor, null),
            "clearing the selection returns to automatic");

        var folder = Directory.CreateTempSubdirectory("nb-island-");
        try
        {
            var store = new StateStore(folder.FullName);
            var personal = new ModuleInfo("org.example.local", "Example", "", "");
            var clock = CardFile.Read(Path.GetFullPath("Examples/SharedCards/WorldClock.notchmodule"));
            options.IslandModules = [clock.ModuleId, personal.Id];
            store.Save(options);
            var local = new Workspace(store.Load(), [personal]);
            check(local.IslandContent(true) == (personal.Id, null), "missing shared card retains personal selection");
            local.Install(local.Preview(clock), store);
            check(local.IslandContent(false) == (clock.ModuleId, personal.Id), "installed card resumes in the first slot");
            var standard = new Workspace(store.Load());
            check(standard.IslandContent(false) == (clock.ModuleId, null), "standard build skips unavailable personal module");
            standard.Change(clock.ModuleId, null, store);
            check(standard.IslandContent(true) == (null, null), "removed card leaves no automatic fallback");
            local = new Workspace(store.Load(), [personal]);
            local.Install(local.Preview(clock), store);
            check(local.IslandContent(false) == (clock.ModuleId, personal.Id), "reinstallation restores both saved slots");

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
            check(new Workspace(choices).Settings.IslandModules.SequenceEqual([full, maxId]),
                "longest shared and personal IDs survive without truncation");
        }
        finally { folder.Delete(true); }
    }
}
