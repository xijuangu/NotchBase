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
        using var host = new DesktopHost(new StateStore(folder), testing: true);
        host.Options.ReduceMotion = true;
        host.Start(false);
        foreach (var builtin in Workspace.BuiltIns)
            Require(host.ChangeModule(builtin.Id, false), "isolate native module workload");
        Pump();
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
