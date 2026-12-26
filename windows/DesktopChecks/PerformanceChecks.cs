using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Text.Json;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Threading;
using NotchBase.Core;
using NotchBase.SDK;
using static NotchBase.Desktop.Program;

namespace NotchBase.Desktop;

// Run in a dedicated DesktopChecks process. The real WPF overlay uses a temporary
// profile with tray integration, pointer polling and system notifications disabled.
internal static class PerformanceChecks
{
    private const int Warmup = 5;
    private const int Cycles = 100;
    private sealed record Probe(string Id, IReadOnlyDictionary<string, int> Counts);
    private static void Report(object data) => Console.WriteLine("PERF " + JsonSerializer.Serialize(data));

    public static void Run(string folder)
    {
        Require(Latency.From(Enumerable.Range(1, 100).Reverse().Select(i => (double)i).ToArray()) ==
            new Latency(50.5, 95), "median and nearest-rank p95");
        Directory.CreateDirectory(folder);
        int idleSeconds = int.TryParse(Environment.GetEnvironmentVariable("NOTCHBASE_PERFORMANCE_IDLE_SECONDS"),
            out int seconds) ? Math.Clamp(seconds, 1, 3600) : 1;
        // Separate startup work from steady-state CPU after the same notification burst.
        CheckNotices(folder, "startup", idleSeconds);
        CheckModules(folder, idleSeconds);
        CheckNotices(folder, "warm", idleSeconds);
    }

    private static void CheckModules(string folder, int idleSeconds)
    {
        using var host = new DesktopHost(new StateStore(folder), testing: true);
        host.Options.ReduceMotion = true;
        host.Start(false);
        // Start from the actual first-run layout, including independently packaged modules.
        foreach (var module in host.Workspace.Modules.Where(m => m.Active))
            Require(host.ChangeModule(module.Id, false), "isolate native module workload");
        Pump();
        Require(!host.Workspace.Modules.Any(m => m.Active), "empty baseline before installing probes");
        var probes = new List<Probe>();
        Report(new { kind = "setup", scope = "DesktopChecks", runtime = Environment.Version.ToString(),
            processors = Environment.ProcessorCount, warmup = Warmup, cycles = Cycles, idleSeconds,
            dpi = VisualTreeHelper.GetDpi(host.Panel.Surface).PixelsPerInchX, renderTier = RenderCapability.Tier >> 16 });
        foreach (var (modules, pages) in new[] { (0, 1), (1, 1), (6, 1), (10, 1), (10, 5), (12, 1) })
        {
            while (probes.Count < modules) probes.Add(Install(host, folder, probes.Count + 1));
            host.Workspace.Resize(pages);
            for (int i = 0; i < modules; i++)
                host.Workspace.Assign(probes[i].Id, i / (modules / pages));
            Require(host.Commit(), "place performance cards");
            Pump();
            Require(Enumerable.Range(0, pages).All(p => host.Workspace.OnPage(p).Count() == modules / pages),
                "each page has its intended cards");
            Measure(host, probes, pages, motion: false);
            if (pages == 5) Measure(host, probes, pages, motion: true);
            host.Options.ReduceMotion = true;

            host.Options.Island = false;
            Require(host.Commit(), "hide idle window");
            Pump();
            Require(!host.Panel.IsVisible, "fully hidden sample");
            Idle(host, probes, pages, "hidden", idleSeconds);
            host.Options.Island = true;
            host.Options.IslandModules = modules == 0 ? [] : [probes[0].Id];
            Require(host.Commit(), "show compact window");
            Pump();
            Idle(host, probes, pages, "compact", idleSeconds);
            host.Panel.Open(0);
            Pump();
            Idle(host, probes, pages, "expanded", idleSeconds);
            host.Options.IslandModules = [];
            host.Panel.Collapse();
            Pump();
            Require(Balanced(probes), "all presentation callbacks paired after idle samples");
        }
        foreach (var item in probes)
            Require(host.ChangeModule(item.Id, false), "disable performance module");
        Pump();
        Require(probes.All(p => p.Counts["stop"] == 1), "all twelve instances stopped exactly once");
        Idle(host, probes, 1, "disabled", idleSeconds);
        Console.WriteLine("PASS WPF native module workload, pagination, compact and hidden lifecycles");
    }

    private static void CheckNotices(string root, string phase, int idleSeconds)
    {
        string folder = Path.Combine(root, "notices-" + phase);
        const int events = 250, updates = 5000;
        long now = 0;
        using var host = new DesktopHost(new StateStore(folder), testing: true, milliseconds: () => now);
        host.Options.Island = false;
        host.Options.EdgeWake = EdgeWake.Off;
        host.Start(false);
        var panel = host.Panel;
        var longText = string.Concat(Enumerable.Repeat("安装包已准备就绪，可以开始测试了。", 8));
        var scrolling = host.PostNotice(Workspace.Timer, new(Right: new(Text: longText)))!;
        PumpFor(450);
        now += 1100;
        host.Notices.SetPaused(true, NoticePause.Menu);
        Pump();
        Require(!panel.IsVisible && !panel.NoticeActive && !panel.ClockActive, "paused text releases the active surface");
        var pause = PerformanceSample.Take();
        PumpFor(idleSeconds * 1000);
        var idle = PerformanceSample.Take();
        Require(host.Notices.Elapsed == 1100 && scrolling.Cancel(), "paused text holds the same reading position");
        host.Options.ReduceMotion = true;
        var all = Enumerable.Range(0, events).Select(_ => host.PostNotice(Workspace.Timer,
            new(new(NoticeIcon.Download, "下载"), new(Value: "0%", Progress: 0)))!).ToArray();
        Require(all.All(t => t != null) && all.Select(t => t.Id).Distinct().Count() == events,
            "identical synthetic events retain distinct identities");
        Pump();
        Require(!panel.IsVisible && !panel.NoticeActive, "queued events create no visible controls");
        host.Notices.SetPaused(false, NoticePause.Menu);
        Pump();
        var original = Control<Button>(panel.Surface, "CompactNotice");
        for (int i = 1; i <= updates; i++)
            Require(all[0].Update(NoticeSide.Right, progress: i / (double)updates), "live progress update");
        Pump();
        Require(original != null && original == Control<Button>(panel.Surface, "CompactNotice"),
            "a burst of progress updates retains the visible control");
        int shown = 0;
        foreach (var ticket in all)
        {
            Require(host.Notices.Current?.Id == ticket.Id && host.Notices.Remaining == 3000 && panel.NoticeActive &&
                Control<Button>(panel.Surface, "CompactNotice") != null, "the current event owns the full visible interval");
            shown++;
            now += 3000;
            host.Notices.Tick();
            Pump();
        }
        var drained = PerformanceSample.Take();
        Require(!panel.IsVisible && !panel.NoticeActive && !panel.SamplingActive && !panel.ClockActive &&
            host.Notices.Current == null && all.All(t => !t.Update(NoticeSide.Right, progress: .8)),
            "completed events release timers, views and update handles");
        PumpFor(idleSeconds * 1000);
        Report(new { kind = "notices", phase, accepted = all.Length, shown, updates, paused = idle.Since(pause),
            playback = drained.Since(idle), empty = PerformanceSample.Take().Since(drained) });
    }

    private static Probe Install(DesktopHost host, string folder, int index)
    {
        string name = $"Probe{index:D2}";
        string path = Path.Combine(folder, name + ".notchplugin");
        var dll = File.ReadAllBytes(Path.Combine("build/windows/performance", name + ".dll"));
        File.WriteAllBytes(path, PluginFile.Pack(dll, "NotchBase", "1.0.0"));
        var review = host.Extensions.Preview(host.Workspace, path);
        Require(review.Id == $"org.example.performance{index:D2}", "independent SDK fixture");
        host.Extensions.Install(host.Workspace, review);
        // Get a live counter reference before warmup. The view itself is not retained.
        var view = host.Extensions.CreateView(review.Id);
        return new(review.Id, (IReadOnlyDictionary<string, int>)view.Tag);
    }

    private static bool Balanced(List<Probe> probes) =>
        probes.All(p => p.Counts["show"] == p.Counts["hide"] && p.Counts["duplicate"] == 0);

    private static void Idle(DesktopHost host, List<Probe> probes, int pages, string state, int seconds)
    {
        int Visible() => probes.Sum(p => p.Counts["show"] - p.Counts["hide"]);
        int visible = Visible();
        Require(state switch
        {
            "compact" => visible == Math.Min(1, probes.Count),
            "expanded" when probes.Count != 0 => visible > 0 && visible <= probes.Count / pages,
            _ => visible == 0
        }, "visibility matches " + state);
        int calls = probes.Sum(p => p.Counts["show"] + p.Counts["hide"] + p.Counts["views"]);
        var before = PerformanceSample.Take();
        PumpFor(seconds * 1000);
        var after = PerformanceSample.Take();
        Require(calls == probes.Sum(p => p.Counts["show"] + p.Counts["hide"] + p.Counts["views"]) &&
            !host.Panel.SamplingActive && !host.Panel.ClockActive, "idle cards avoid repeating view work");
        Report(new { kind = "idle", installed = probes.Count, active = state == "disabled" ? 0 : probes.Count,
            pages, state, visible, resources = after.Since(before) });
    }

    private static void Measure(DesktopHost host, List<Probe> probes, int pages, bool motion)
    {
        host.Options.ReduceMotion = !motion;
        var panel = host.Panel;
        var open = new double[Cycles];
        var close = new double[Cycles];
        var opened = new double[Cycles];
        var closed = new double[Cycles];
        for (int i = 0; i < Warmup; i++)
        {
            Transition(panel, i % pages, motion);
            Transition(panel, null, motion);
        }
        Require(Balanced(probes), "warmup returns to compact");
        int Total(string key) => probes.Sum(p => p.Counts[key]);
        int views = Total("views"), shows = Total("show"), hides = Total("hide");
        var before = PerformanceSample.Take();
        for (int i = 0; i < Cycles; i++)
        {
            (open[i], opened[i]) = Transition(panel, i % pages, motion);
            (close[i], closed[i]) = Transition(panel, null, motion);
        }
        var after = PerformanceSample.Take();
        views = Total("views") - views;
        shows = Total("show") - shows;
        hides = Total("hide") - hides;
        Require(views == Cycles * (probes.Count / pages), "only the opened page constructs card views");
        Require(Balanced(probes) && (probes.Count == 0 || shows >= Cycles), "visible callbacks pair on every cycle");
        Require(after.Private > 0 && after.WorkingSet > 0, "process memory counters available");
        Report(new { kind = "cycles", modules = probes.Count, pages, motion, cycles = Cycles, views, shows, hides,
            openRequestMs = Latency.From(open), openReadyMs = Latency.From(opened),
            closeRequestMs = Latency.From(close), closeReadyMs = Latency.From(closed),
            resources = after.Since(before) });
    }

    // Request ends on return. Ready includes dispatcher idle and, with motion on,
    // the final layout dimensions or removal of the closing clip. No FPS inference.
    private static (double Request, double Ready) Transition(IslandWindow panel, int? page, bool motion)
    {
        var surface = panel.Surface;
        long start = Stopwatch.GetTimestamp();
        if (page.HasValue) panel.Open(page);
        else panel.Collapse();
        double request = Stopwatch.GetElapsedTime(start).TotalMilliseconds;
        if (motion) AwaitTransition(surface, page.HasValue, start);
        Pump();
        double ready = Stopwatch.GetElapsedTime(start).TotalMilliseconds;
        Require(panel.IsVisible && panel.Session.Expanded == page.HasValue && surface.Clip == null &&
            (page == null || panel.Session.Page == page) && ((Panel)surface.Child).Children.Count == 1,
            "settled overlay state and current page");
        return (request, ready);
    }

    private static void AwaitTransition(Border surface, bool opening, long start)
    {
        double height = (double)surface.GetAnimationBaseValue(FrameworkElement.HeightProperty);
        double width = (double)surface.GetAnimationBaseValue(FrameworkElement.WidthProperty);
        bool Complete() => opening
            ? surface.Height == height && surface.Width == width && Math.Abs(surface.ActualHeight - height) < 1
            : surface.Clip == null;
        Require(opening || surface.Clip is RectangleGeometry, "closing animation started");
        // A slow compositor may skip intermediate frames. Observe the WPF target
        // after layout without requiring a particular number of rendered frames.
        var frame = new DispatcherFrame();
        var timer = new DispatcherTimer(DispatcherPriority.Background) { Interval = TimeSpan.FromMilliseconds(5) };
        timer.Tick += (_, _) =>
        {
            if (Complete() || Stopwatch.GetElapsedTime(start).TotalSeconds >= 5) frame.Continue = false;
        };
        timer.Start();
        try { Dispatcher.PushFrame(frame); }
        finally { timer.Stop(); }
        Require(Complete(), "WPF transition completed");
    }
}
