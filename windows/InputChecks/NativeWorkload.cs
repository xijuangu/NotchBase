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
            ReopenImports(pointer, exe, settings, plugins, owned);
            BundledImports(pointer, exe, settings, plugins, owned);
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
            foreach (var (count, pages) in new[] { (0, 1), (1, 1), (2, 1), (6, 1), (10, 1), (10, 5), (12, 1) })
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

    // The same 2.9 profile gets four separate SDK packages in one desktop session.
    // Normal exit matters here: the old settings must not replace the new registrations.
    private static void ReopenImports(Pointer pointer, string exe, string settings, string plugins, List<string> owned)
    {
        Probe Get(string file)
        {
            string path = Path.Combine(Environment.GetEnvironmentVariable("GITHUB_WORKSPACE")!,
                "build", "windows", "plugins", file + ".notchplugin");
            var bytes = File.ReadAllBytes(path);
            using var info = JsonDocument.Parse(bytes);
            return new(info.RootElement.GetProperty("id").GetString()!, info.RootElement.GetProperty("title").GetString()!,
                path, Digest(bytes));
        }
        Probe[] cards = [Get("org.example.pages-1.1.0"), Get("DropCount"),
            Get("org.example.transfer-1.1.0"), Get("org.example.session-1.0.0")];
        using (var file = new FileStream(settings, FileMode.CreateNew, FileAccess.Write))
        {
            owned.Add(settings);
            JsonSerializer.Serialize(file, new
            {
                Island = true, Hover = false, ClickThrough = false, ReduceMotion = true, Pages = 2, IslandOpacity = 50,
                IslandModules = new[] { "quick-access", "system-monitor" }, FocusSeconds = 83,
                Order = new[] { new { Id = "system-monitor", Page = 0 }, new { Id = "focus-timer", Page = 0 },
                    new { Id = "quick-access", Page = 1 } }
            });
        }
        using var input = new CardSource(text: "校对标题\n准备图片\n检查链接\n试读\n留档\n分发");
        foreach (bool first in new[] { true, false })
        {
            pointer.Move(input.Position);
            FullAppProbe.Launch(pointer, exe, first ? "install four SDK examples" : "reload four approved examples", app =>
            {
                pointer.Click(FindControl(app.Id, "查看常用入口", requireEnabled: true));
                if (first)
                {
                    FindControl(app.Id, "添加常用入口");
                    foreach (var card in cards)
                    {
                        var archive = Path.Combine(plugins, card.Hash + ".notchplugin");
                        Require(!File.Exists(archive), "fresh copy of " + card.Id);
                        owned.Add(archive);
                        Install(pointer, exe, app.Id, card, settings);
                        Require(Digest(File.ReadAllBytes(archive)) == card.Hash, "installed " + card.Id);
                        if (card != cards[0]) continue;
                        var target = FindControl(app.Id, "待办 0 / 0");
                        input.DropOn(pointer, target, expandedHost: app.Id);
                        FindControl(app.Id, "待办 6 / 6");
                        pointer.Click(FindControl(app.Id, "校对标题", requireEnabled: true));
                        FindControl(app.Id, "待办 5 / 6");
                    }
                }
                else FindControl(app.Id, "待办 5 / 6");
                pointer.Move(input.Position);
                InstallerChecks.ExitFromSettings(exe, app);
            });
            using var saved = ReadSettings(settings);
            var root = saved.RootElement;
            var registrations = root.GetProperty("Plugins");
            var layout = root.GetProperty("Order").EnumerateArray().ToArray();
            Require(root.GetProperty("Pages").GetInt32() == 2 && root.GetProperty("IslandOpacity").GetInt32() == 50 &&
                registrations.EnumerateObject().Count() == 4 && cards.All(card =>
                    registrations.GetProperty(card.Id).GetProperty("Info").GetProperty("PackageHash").GetString() == card.Hash &&
                    layout.Any(row => row.GetProperty("Id").GetString() == card.Id && row.GetProperty("Enabled").GetBoolean() &&
                        row.GetProperty("Page").GetInt32() == 1)), "four approved examples remain enabled on the second page");
        }
        foreach (var path in owned) Require(Remove(() => File.Delete(path)), "removed verified import fixture");
        owned.Clear();
    }

    // Use the published binary to approve the three packages built by the author tools.
    // Start from a 2.9 profile whose owner already removed the bundled versions.
    private static void BundledImports(Pointer pointer, string exe, string settings, string plugins, List<string> owned)
    {
        string[] old = ["system-monitor", "focus-timer", "quick-access"];
        string[] names = ["CPU 与内存", "专注计时", "常用入口"];
        var cards = old.Select((shortId, index) =>
        {
            string id = "dev.notchbase." + shortId;
            var source = Path.Combine(Environment.GetEnvironmentVariable("GITHUB_WORKSPACE")!,
                "build", "windows", "plugins", id + "-1.0.0.notchplugin");
            return new Probe(id, names[index], source, Digest(File.ReadAllBytes(source)));
        }).ToArray();
        using (var file = new FileStream(settings, FileMode.CreateNew, FileAccess.Write))
        {
            owned.Add(settings);
            JsonSerializer.Serialize(file, new
            {
                Island = true, Hover = false, ClickThrough = false, ReduceMotion = true, Pages = 1,
                IslandModules = new[] { old[0], old[2] }, FocusSeconds = 83, SampleSeconds = 10,
                Order = old.Select(id => new { Id = id, Enabled = false, Removed = true })
            });
        }
        FullAppProbe.Launch(pointer, exe, "bundled imports", app =>
        {
            FindControl(app.Id, "展开 NotchBase");
            foreach (var card in cards)
            {
                var archive = Path.Combine(plugins, card.Hash + ".notchplugin");
                Require(!File.Exists(archive), "fresh independent copy of " + card.Id);
                owned.Add(archive);
                Install(pointer, exe, app.Id, card, settings);
                Require(Digest(File.ReadAllBytes(archive)) == card.Hash, "verified " + card.Title);
            }
        });
        pointer.Move(new Point(pointer.Top.X, pointer.Top.Y + 140));
        FullAppProbe.Launch(pointer, exe, "reopen independently installed modules", app =>
        {
            var left = FindControl(app.Id, "查看" + cards[0].Title);
            var right = FindControl(app.Id, "查看" + cards[2].Title);
            Require(left.X < right.X, "preserved both compact selections after independent installation");
            pointer.Click(left);
            FindControl(app.Id, "开始", requireEnabled: true);
            CheckProfile(settings, cards, 1);
        });
        foreach (var path in owned) Require(Remove(() => File.Delete(path)), "removed test copy before sampling");
        owned.Clear();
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
        // Every fixture here adds a new receipt. Opening the old file even with
        // FileShare.Delete can block Windows from replacing it during approval.
        long previousLength = new FileInfo(settings).Length;
        foreach (var label in new[] { "我信任此模块的来源", "安装并启用" })
        {
            var point = FindControl(process, label, requireEnabled: true);
            Require(SpinWait.SpinUntil(() => Hit(point, process), 2000), $"host review can receive {label}");
            pointer.Click(point);
        }
        Require(SpinWait.SpinUntil(() =>
        {
            try
            {
                if (new FileInfo(settings).Length == previousLength) return false;
                using var doc = ReadSettings(settings);
                return doc.RootElement.TryGetProperty("Plugins", out var imports) &&
                    imports.TryGetProperty(probe.Id, out var receipt) &&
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
        var window = WindowFromPoint(compact);
        bool OnPanel(Point point) => Hit(point, app.Id) && WindowFromPoint(point) == window;
        pointer.Press(compact);
        pointer.Release();
        // The UI Automation tree can already expose the new cards while the layered
        // window still hit-tests as a 31-DIP island. Wait for the actual surface.
        Require(SpinWait.SpinUntil(() => OnPanel(below), 3000), $"published panel expanded for {name}");
        var panel = AutomationElement.FromHandle(window);
        Point first = default;
        int size = probes.Length / pages;
        for (int page = 0; page < pages; page++)
        {
            if (page > 0)
            {
                var dot = FindControl(app.Id, $"第 {page + 1} 页");
                Require(OnPanel(dot), $"page {page + 1} control is on the published panel");
                pointer.Press(dot);
                pointer.Release();
            }
            first = CheckPage(panel, OnPanel, probes[(page * size)..((page + 1) * size)]);
        }
        bool Expanded() => OnPanel(below) && OnPanel(first);
        if (pages > 1)
        {
            // Separate the hover over the last page button from the cost of the cards.
            FullAppProbe.Measure(app, $"{name} state=page-button page={pages} cards={size}", Expanded);
            FullAppProbe.Measure(app, $"{name} state=page-button-repeat page={pages} cards={size}", Expanded);
        }
        pointer.Move(first);
        FullAppProbe.Measure(app, $"{name} state=expanded page={pages} cards={size}", Expanded);
        FullAppProbe.Measure(app, $"{name} state=expanded-repeat page={pages} cards={size}", Expanded);
    }

    // Re-read the first control's bounds while WPF settles the ScrollViewer. Other
    // cards may be partly or fully clipped, but the stack builds the entire page.
    private static Point CheckPage(AutomationElement panel, Func<Point, bool> onPanel, Probe[] page)
    {
        string title = page.Length == 0 ? "打开设置" : page[0].Title;
        AutomationElement? Named(string name) => panel.FindFirst(TreeScope.Descendants,
            new PropertyCondition(AutomationElement.NameProperty, name));
        Point first = default;
        bool Ready()
        {
            try
            {
                var item = Named(title);
                if (item == null || item.Current.IsOffscreen) return false;
                var bounds = item.Current.BoundingRectangle;
                if (bounds.IsEmpty || bounds.Width <= 0 || bounds.Height <= 0) return false;
                first = new Point((int)(bounds.Left + bounds.Width / 2), (int)(bounds.Top + bounds.Height / 2));
                return onPanel(first);
            }
            catch (ElementNotAvailableException) { return false; }
        }
        Require(SpinWait.SpinUntil(Ready, 3000), $"expected page starting at {title} is visible on the published panel");
        // A title alone is not proof of activation. Each SDK fixture also renders
        // exactly one progress bar. Count offscreen controls as well as visible ones.
        Require(page.All(p => Named(p.Title) != null), $"all {page.Length} expected card titles are on this page");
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
