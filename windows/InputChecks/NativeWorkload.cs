using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Linq;
using System.Security.Cryptography;
using System.Text.Json;
using System.Threading;
using System.Windows.Automation;
using static NotchBase.InputChecks.IslandChecks;
using static NotchBase.InputChecks.Program;

namespace NotchBase.InputChecks;

// The published app issues every approval and renders the cards in its own process.
internal static class NativeWorkload
{
    private sealed record Probe(string Id, string Title, string Source, string Hash);

    public static void Run(Pointer pointer, string exe, string profile)
    {
        var settings = Path.Combine(profile, "settings.json");
        var plugins = Path.Combine(profile, "Plugins");
        Require(!Directory.Exists(plugins) || !Directory.EnumerateFileSystemEntries(plugins).Any(),
            "empty plugin directory before native samples");
        var temp = Directory.CreateTempSubdirectory("nb-native-");
        var owned = new List<string>();
        try
        {
            var probes = Enumerable.Range(1, 12).Select(i => Package(temp.FullName, i)).ToArray();
            using (var file = new FileStream(settings, FileMode.CreateNew, FileAccess.Write))
            {
                owned.Add(settings);
                WriteLayout(file, [], 1, default);
            }
            FullAppProbe.Launch(pointer, exe, "native imports", host =>
            {
                FindControl(host.Id, "展开 NotchBase");
                foreach (var probe in probes)
                {
                    var archive = Path.Combine(plugins, probe.Hash + ".notchplugin");
                    Require(!File.Exists(archive), $"fresh import of {probe.Id}");
                    owned.Add(archive);
                    Install(pointer, exe, host.Id, probe, settings);
                    Require(Digest(File.ReadAllBytes(archive)) == probe.Hash, $"verified installed copy of {probe.Id}");
                }
            });

            // Keep the original per-package DPAPI receipts intact. Only vary the enabled
            // set and placement between launches, without re-importing any fixture.
            using var installed = ReadSettings(settings);
            var receipts = installed.RootElement.GetProperty("Plugins");
            Console.WriteLine("PERF native setup: published standard app, static SDK cards, built-ins off, " +
                "hover off, reduced motion, one launch per layout, warmup_ms=1000 sample_ms=3000");
            foreach (var (count, pages) in new[] { (0, 1), (1, 1), (6, 1), (10, 1), (10, 5), (12, 1) })
            {
                var selected = probes[..count];
                using (var file = new FileStream(settings, FileMode.Truncate, FileAccess.Write))
                    WriteLayout(file, selected, pages, receipts);
                var name = $"native modules={count} pages={pages}";
                pointer.Move(new Point(pointer.Top.X, pointer.Top.Y + 100));
                FullAppProbe.Launch(pointer, exe, name, app =>
                {
                    CheckProfile(settings, selected, pages);
                    Sample(pointer, app, name, selected, pages);
                    CheckProfile(settings, selected, pages);
                });
            }
        }
        finally
        {
            // A single locked file must not prevent cleaning the other test artifacts.
            bool clean = true;
            foreach (var path in owned) clean &= Remove(() => File.Delete(path));
            clean &= Remove(() => temp.Delete(true));
            Require(clean, "removed only the native sample profile and its installed copies");
        }
    }

    private static bool Remove(Action remove) => SpinWait.SpinUntil(() =>
    {
        try { remove(); return true; }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { return false; }
    }, 2000);

    private static string Digest(byte[] data) => Convert.ToHexStringLower(SHA256.HashData(data));

    private static Probe Package(string folder, int index)
    {
        string slot = index.ToString("D2"), id = "org.example.performance" + slot, title = "进度 " + slot;
        var path = Path.Combine(Environment.GetEnvironmentVariable("GITHUB_WORKSPACE")!,
            "build", "windows", "performance", $"Probe{slot}.dll");
        var dll = File.ReadAllBytes(path);
        var package = JsonSerializer.SerializeToUtf8Bytes(new
        {
            format = 1, platform = "windows-x64", id, title, summary = "进度示例",
            author = "NotchBase", version = "1.0.0", sha256 = Digest(dll), payload = dll
        });
        var source = Path.Combine(folder, $"Probe{slot}.notchplugin");
        File.WriteAllBytes(source, package);
        return new(id, title, source, Digest(package));
    }

    private static void Install(Pointer pointer, string exe, int process, Probe probe, string settings)
    {
        using var open = Process.Start(new ProcessStartInfo(exe) { UseShellExecute = false, ArgumentList = { probe.Source } })!;
        try { Require(open.WaitForExit(15000) && open.ExitCode == 0, $"forwarded {probe.Id} to standard host"); }
        finally { if (!open.HasExited) { open.Kill(); open.WaitForExit(5000); } }
        foreach (var label in new[] { "我信任此模块的来源", "安装并启用" })
        {
            var point = FindControl(process, label);
            Require(SpinWait.SpinUntil(() => Hit(point, process), 2000), $"host review can receive {label}");
            pointer.Press(point);
            pointer.Release();
        }
        Require(SpinWait.SpinUntil(() =>
        {
            try
            {
                using var doc = ReadSettings(settings);
                return doc.RootElement.GetProperty("Plugins").TryGetProperty(probe.Id, out var receipt) &&
                    receipt.GetProperty("Info").GetProperty("PackageHash").GetString() == probe.Hash;
            }
            catch (IOException) { return false; }
        }, 5000), $"host approved {probe.Id}");
    }

    private static void WriteLayout(Stream file, Probe[] probes, int pages, JsonElement receipts)
    {
        string[] builtins = ["system-monitor", "focus-timer", "quick-access"];
        var disabled = builtins.Select(id => new { Id = id, Page = 0, Enabled = false, Imported = false });
        int pageSize = Math.Max(1, probes.Length / pages);
        var active = probes.Select((probe, i) => new
        {
            probe.Id, Page = i / pageSize, Enabled = true, Imported = true
        });
        JsonSerializer.Serialize(file, new
        {
            Island = true, IslandOpacity = 70, Hover = false, CloseDelay = 250, ReduceMotion = true,
            Pages = pages, Order = disabled.Concat(active), IslandModules = probes.Take(1).Select(p => p.Id),
            Plugins = probes.ToDictionary(p => p.Id, p => receipts.GetProperty(p.Id))
        });
    }

    private static void Sample(Pointer pointer, Process app, string name, Probe[] probes, int pages)
    {
        var below = new Point(pointer.Top.X, pointer.Top.Y + 100);
        var compact = FindControl(app.Id, probes.Length == 0 ? "展开 NotchBase" : "查看" + probes[0].Title);
        FullAppProbe.Measure(app, name + " state=compact", () => Hit(compact, app.Id) && !Hit(below, app.Id));
        pointer.Press(compact);
        pointer.Release();
        Point first = default;
        int size = probes.Length / pages;
        for (int page = 0; page < pages; page++)
        {
            if (page > 0)
            {
                pointer.Press(FindControl(app.Id, $"第 {page + 1} 页"));
                pointer.Release();
            }
            first = CheckPage(app.Id, probes[(page * size)..((page + 1) * size)]);
        }
        FullAppProbe.Measure(app, $"{name} state=expanded page={pages} cards={size}",
            () => Hit(below, app.Id) && Hit(first, app.Id));
    }

    // A placement or title alone is not proof of activation. Every SDK fixture renders
    // exactly one progress bar. The regular WPF stack includes offscreen cards too.
    private static Point CheckPage(int process, Probe[] page)
    {
        var first = FindControl(process, page.Length == 0 ? "打开设置" : page[0].Title);
        Require(Hit(first, process), "expected page is visible in the published process");
        var panel = AutomationElement.FromHandle(WindowFromPoint(first));
        var bars = panel.FindAll(TreeScope.Descendants,
            new PropertyCondition(AutomationElement.ControlTypeProperty, ControlType.ProgressBar));
        Require(bars.Count == page.Length, $"expected {page.Length} native progress bars, found {bars.Count}");
        return first;
    }

    private static void CheckProfile(string settings, Probe[] probes, int pages)
    {
        using var file = ReadSettings(settings);
        var root = file.RootElement;
        var imports = root.GetProperty("Plugins");
        var enabled = root.GetProperty("Order").EnumerateArray().Where(p => p.GetProperty("Enabled").GetBoolean());
        bool Valid(JsonElement placement, int i)
        {
            var probe = probes[i];
            var receipt = imports.GetProperty(probe.Id);
            return placement.GetProperty("Id").GetString() == probe.Id &&
                placement.GetProperty("Imported").GetBoolean() &&
                placement.GetProperty("Page").GetInt32() == i * pages / probes.Length &&
                receipt.GetProperty("Info").GetProperty("PackageHash").GetString() == probe.Hash &&
                !string.IsNullOrEmpty(receipt.GetProperty("Proof").GetString()) &&
                receipt.GetProperty("Diagnostic").GetProperty("Stage").GetInt32() == 0;
        }
        Require(root.GetProperty("Pages").GetInt32() == pages && imports.EnumerateObject().Count() == probes.Length &&
            enabled.Count() == probes.Length && enabled.Select(Valid).All(valid => valid),
            $"verified {probes.Length} active approvals across {pages} pages");
    }
}
