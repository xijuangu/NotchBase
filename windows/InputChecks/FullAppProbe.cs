using System;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Linq;
using System.Text.Json;
using System.Threading;
using static NotchBase.InputChecks.Program;
using static NotchBase.InputChecks.IslandChecks;

namespace NotchBase.InputChecks;

// Called only after the hosted-desktop and clean-profile checks in Program.
internal static class FullAppProbe
{
    public static void Run(Pointer pointer, string exe, string profile)
    {
        Directory.CreateDirectory(profile);
        var settings = Path.Combine(profile, "settings.json");
        var below = new Point(pointer.Top.X, pointer.Top.Y + 100);
        string[] all = ["system-monitor", "focus-timer", "quick-access"];
        Probe("empty", [], "展开 NotchBase");
        Probe("default", null, "查看CPU 与内存");
        Probe("one", ["focus-timer"], "查看专注计时");
        Probe("two", ["system-monitor", "focus-timer"], "查看CPU 与内存", "查看专注计时");

        void Probe(string name, string[]? selection, string first, string? second = null)
        {
            // Omit the settings file for a true first launch. Keep the other scenes
            // on the legacy click behavior so earlier measurements remain comparable.
            pointer.Move(below);
            Require(!File.Exists(settings), $"clean profile for {name}");
            if (selection != null)
            {
                using var file = new FileStream(settings, FileMode.CreateNew, FileAccess.Write);
                JsonSerializer.Serialize(file, new
                {
                    Island = true, IslandOpacity = 70, Hover = false, CloseDelay = 250,
                    Order = all.Select(id => new { Id = id, Enabled = selection.Length > 0 }),
                    IslandModules = selection
                });
            }
            try
            {
                Launch(pointer, exe, name, app =>
                {
                    var left = FindControl(app.Id, first);
                    var right = second == null ? left : FindControl(app.Id, second);
                    Measure(app, name, () => Hit(left, app.Id) == (selection != null) && Hit(right, app.Id) == (selection != null) &&
                        (second == null || left.X < right.X) && !Hit(below, app.Id));
                    if (selection != null) return;
                    pointer.Move(pointer.Top);
                    Require(SpinWait.SpinUntil(() => Hit(below, app.Id), 3000), "default top edge opens the panel");
                    var timer = FindControl(app.Id, "开始");
                    bool Expanded() => Hit(below, app.Id) && Hit(timer, app.Id);
                    Measure(app, "expanded", Expanded);
                    Measure(app, "expanded-repeat", Expanded);
                    pointer.Move(below);
                    Measure(app, "expanded-away-from-header", Expanded);
                });
            }
            finally { File.Delete(settings); }
        }
    }

    internal static void Launch(Pointer pointer, string exe, string name, Action<Process> exercise)
    {
        using var app = Process.Start(new ProcessStartInfo(exe, "--startup") { UseShellExecute = false })!;
        try
        {
            Require(app.WaitForInputIdle(15000) && !app.HasExited, $"published host started for {name}");
            exercise(app);
        }
        finally
        {
            pointer.Release();
            if (!app.HasExited) app.Kill();
            Require(app.WaitForExit(5000), $"probe stopped for {name}");
        }
    }

    // Keep automation and window checks outside the measured interval. Compare runs
    // on equivalent hosts rather than treating shared VM load as a performance gate.
    internal static void Measure(Process app, string name, Func<bool> inState, int warmup = 1000, int sample = 3000)
    {
        Thread.Sleep(warmup);
        Require(!app.HasExited && inState(), $"entered {name}");
        app.Refresh();
        long before = app.WorkingSet64;
        var startCpu = app.TotalProcessorTime;
        var interval = Stopwatch.StartNew();
        Thread.Sleep(sample);
        app.Refresh();
        var cpu = app.TotalProcessorTime - startCpu;
        interval.Stop();
        long after = app.WorkingSet64;
        Require(!app.HasExited && inState(), $"remained {name}");
        const double mib = 1048576.0;
        Console.WriteLine(FormattableString.Invariant(
            $"PASS PERF {name} elapsed_s={interval.Elapsed.TotalSeconds:F2} cpu_ms={cpu.TotalMilliseconds:F2} working_set_start_mib={before / mib:F1} working_set_end_mib={after / mib:F1}"));
        if (name == "hidden")
            Console.WriteLine($"HIDDEN: {interval.Elapsed.TotalSeconds:F2} s, CPU {cpu.TotalMilliseconds:F2} ms, working set {after / mib:F1} MiB");
    }
}
