using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Threading;
using System.Threading.Tasks;
using System.Windows.Automation;
using System.Linq;
using System.Text.Json;
using Point = System.Drawing.Point;

namespace NotchBase.InputChecks;

internal static class Program
{
    private const int NoDesktop = 77;
    private static string? Env(string name) => Environment.GetEnvironmentVariable(name);

    // Only the ephemeral Windows job for this repository may issue real cursor events.
    [MTAThread]
    public static int Main(string[] args)
    {
        if (Env("GITHUB_ACTIONS") != "true" || Env("RUNNER_ENVIRONMENT") != "github-hosted" ||
            Env("RUNNER_OS") != "Windows" || string.IsNullOrEmpty(Env("GITHUB_WORKSPACE")) ||
            string.IsNullOrEmpty(Env("RUNNER_TEMP")) ||
            args is not ["--standard" or "--island" or "--example"] and not ["--installer", _, _])
        {
            Console.Error.WriteLine("InputChecks only runs on an isolated GitHub-hosted Windows runner.");
            return 2;
        }
        if (args is ["--installer", var process, var digest])
            return InstallerChecks.SaveAndExit(process, digest);
        bool example = args[0] == "--example";
        var exe = Path.Combine(Env("GITHUB_WORKSPACE")!, "build", "windows", example ? "personal" : "publish", "NotchBase.exe");
        var profile = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "NotchBase");
        string[] records = ["settings.json", "text-shelf.json", "file-shelf.json"];
        var plugins = Path.Combine(profile, "Plugins");
        if (!File.Exists(exe) || Directory.Exists(plugins) && Directory.EnumerateFileSystemEntries(plugins).Any() ||
            Process.GetProcessesByName("NotchBase").Length != 0 || records.Any(f => File.Exists(Path.Combine(profile, f))))
        {
            Console.Error.WriteLine("Expected a published host, clean settings and no running NotchBase instance.");
            return 2;
        }
        if (!Pointer.TryOpen(out var mouse, out var reason))
        {
            Console.WriteLine($"::warning::SKIP native input check — {reason}");
            return NoDesktop;
        }

        using var pointer = mouse!;
        if (example) return ExerciseCounter(pointer, exe, Path.Combine(profile, "settings.json"));
        try
        {
            if (args[0] == "--island")
            {
                IslandChecks.FirstLaunch(pointer, exe, profile);
                IslandChecks.ClickEdge(pointer, exe, profile);
                IslandChecks.TemporaryNotice(pointer, exe, profile);
                IslandChecks.Shortcut(pointer, exe, profile);
                IslandChecks.ShortcutConflict(pointer, exe, profile);
                IslandChecks.Navigate(pointer, exe, profile);
                IslandChecks.SettingsInFront(pointer, exe, profile);
                IslandChecks.Run(pointer, exe, profile);
            }
            else
            {
                FullAppProbe.Run(pointer, exe, profile);
                ExerciseStandard(pointer, exe, profile);
                PluginChecks.Run(pointer, exe, profile);
                NativeWorkload.Run(pointer, exe, profile);
            }
            return 0;
        }
        catch (Exception e)
        {
            Console.Error.WriteLine(e);
            return 1;
        }
    }

    private static void ExerciseStandard(Pointer pointer, string exe, string profile)
    {
        var settings = Path.Combine(profile, "settings.json");
        using var fixture = new CardSource();
        var source = fixture.Position;
        Directory.CreateDirectory(profile);
        using (var input = new StreamWriter(new FileStream(settings, FileMode.CreateNew, FileAccess.Write)))
            input.Write("""{"Island":false,"Hover":true}""");
        pointer.Move(source);
        using var host = Process.Start(new ProcessStartInfo(exe, "--startup") { UseShellExecute = false })!;
        try
        {
            Require(host.WaitForInputIdle(15000) && !host.HasExited, "published host started");
            var top = pointer.Top;
            FullAppProbe.Measure(host, "hidden", () => !IslandChecks.Hit(top, host.Id), warmup: 1800, sample: 5000);

            pointer.Move(top);
            Thread.Sleep(1000);
            Require(IslandChecks.Hit(FindControl(host.Id, "开始"), host.Id), "the timer is visible on the default page");
            var close = FindControl(host.Id, "收起面板");
            Require(IslandChecks.Hit(close, host.Id), "the header can receive input");
            var panel = IslandChecks.WindowFromPoint(close);
            pointer.Press(close);
            pointer.Release();
            pointer.Move(source);
            Require(SpinWait.SpinUntil(() => !IslandChecks.IsWindowVisible(panel), 2500), "collapse hides the whole panel");
            fixture.MoveWindow(pointer, panel);
            Thread.Sleep(350);
            pointer.Move(top);
            Thread.Sleep(1000);
            pointer.Press(FindControl(host.Id, "设置"));
            pointer.Release();
            var destination = FindControl(host.Id, "预览面板");
            Thread.Sleep(500);
            fixture.DropOn(pointer, destination, panel);
            var install = FindControl(host.Id, "安装并启用", requireEnabled: true);
            var title = FindControl(host.Id, "世界时钟");
            var dialog = IslandChecks.WindowFromPoint(install);
            Require(IslandChecks.WindowFromPoint(title) == dialog, "review identifies the selected long-path card");
            Require(!Installed(), "card import waits for confirmation");
            pointer.Click(install);
            var installed = SpinWait.SpinUntil(Installed, 5000);
            if (!installed && IslandChecks.IsWindowVisible(dialog))
                throw new InvalidOperationException("FAIL shared card confirmation dialog remained open.");
            Require(installed, "installed the selected long-path card with its original contents");
            Require(!File.Exists(Path.Combine(profile, "file-shelf.json")) &&
                    !File.Exists(Path.Combine(profile, "text-shelf.json")), "no legacy lists created");
        }
        finally
        {
            pointer.Release();
            if (!host.HasExited) { host.Kill(); host.WaitForExit(5000); }
            File.Delete(settings);
        }

        bool Installed()
        {
            try
            {
                using var doc = ReadSettings(settings);
                if (!doc.RootElement.TryGetProperty("Cards", out var cards)) return false;
                if (cards.TryGetProperty("shared.dev.notchbase.markdown", out _))
                    throw new InvalidOperationException("FAIL installed the 260-character prefix card.");
                if (!cards.TryGetProperty("shared.dev.notchbase.worldclock", out var json)) return false;
                using var installed = JsonDocument.Parse(json.GetString()!);
                var sample = Path.Combine(Env("GITHUB_WORKSPACE")!, "Examples", "SharedCards", "WorldClock.notchmodule");
                using var expected = JsonDocument.Parse(File.ReadAllBytes(sample));
                Require(JsonElement.DeepEquals(installed.RootElement, expected.RootElement), "saved all shared card fields");
                return true;
            }
            catch (IOException) { return false; }
        }
    }

    // Exercise the compiled personal app twice, independent of the SDK unit-test host.
    private static int ExerciseCounter(Pointer pointer, string exe, string settings)
    {
        try
        {
            Directory.CreateDirectory(Path.GetDirectoryName(settings)!);
            // A personal module pinned beside the timer must open its own page,
            // even with hover disabled and a different default page.
            using (var file = new StreamWriter(new FileStream(settings, FileMode.CreateNew, FileAccess.Write)))
                file.Write("""
                    {"Island":true,"Hover":false,"Pages":2,"Order":[{"Id":"org.example.counter","Page":1}],
                     "IslandModules":["focus-timer","org.example.counter"]}
                    """);
            var top = pointer.Top;
            foreach (var count in new[] { "1", "2" })
            {
                pointer.Move(new Point(top.X, top.Y + 140));
                using var app = Process.Start(new ProcessStartInfo(exe, "--startup") { UseShellExecute = false })!;
                try
                {
                    Require(app.WaitForInputIdle(15000) && !app.HasExited, "example personal build starts");
                    Thread.Sleep(600);
                    var timer = FindControl(app.Id, "查看专注计时");
                    var counter = FindControl(app.Id, "查看随手计数");
                    Require(timer.X < counter.X && IslandChecks.Hit(counter, app.Id), "personal module is on the right");
                    pointer.Press(counter);
                    pointer.Release();
                    Thread.Sleep(500);
                    var button = FindControl(app.Id, "加一次");
                    pointer.Slide(counter, button);
                    pointer.Press(button);
                    pointer.Release();
                    Require(SpinWait.SpinUntil(() => SavedCount(settings) == count, 5000),
                        $"real SDK counter stored {count} across launches");
                }
                finally
                {
                    if (!app.HasExited) { app.Kill(); app.WaitForExit(5000); }
                }
            }
            return 0;
        }
        catch (Exception error) { Console.Error.WriteLine(error); return 1; }
        finally { File.Delete(settings); }

    }

    internal static string? SavedCount(string settings)
    {
        try
        {
            using var doc = ReadSettings(settings);
            return doc.RootElement.TryGetProperty("ExtensionData", out var data) &&
                data.TryGetProperty("org.example.counter", out var counter) &&
                counter.TryGetProperty("count", out var saved) ? saved.GetString() : null;
        }
        catch (IOException) { return null; }
    }

    // Keep the handle open only while reading. Sharing delete access alone does not guarantee replacement.
    internal static JsonDocument ReadSettings(string path)
    {
        using var file = File.Open(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete);
        return JsonDocument.Parse(file);
    }

    internal static Point FindControl(int process, string name, bool requireEnabled = false, nint within = 0) => Task.Run(() =>
    {
        // UI Automation runs on a worker so neither WPF message loop is blocked.
        var root = new PropertyCondition(AutomationElement.ProcessIdProperty, process);
        var row = new PropertyCondition(AutomationElement.NameProperty, name);
        Point? previous = null;
        for (int i = 0; i < 20; i++)
        {
            // Owned WPF dialogs can be descendants of the settings window in UI Automation.
            // Scope hit testing to the actual dialog HWND when one is expected.
            IEnumerable<AutomationElement> windows = within == 0
                ? AutomationElement.RootElement.FindAll(TreeScope.Children, root).Cast<AutomationElement>()
                : [AutomationElement.FromHandle(within)];
            foreach (var window in windows)
            {
                try
                {
                    var item = window.FindFirst(TreeScope.Descendants, row);
                    if (item == null) continue;
                    var bounds = item.Current.BoundingRectangle;
                    if (bounds.IsEmpty || item.Current.IsOffscreen) continue;
                    var point = new Point((int)(bounds.Left + bounds.Width / 2), (int)(bounds.Top + bounds.Height / 2));
                    // WPF can expose the dialog before it finishes centering and enabling its buttons.
                    if (requireEnabled)
                    {
                        if (!item.Current.IsEnabled || IslandChecks.WindowFromPoint(point) != window.Current.NativeWindowHandle)
                        {
                            previous = null;
                            continue;
                        }
                        if (previous != point) { previous = point; continue; }
                    }
                    Require(item.Current.Name == name, requireEnabled
                        ? $"found enabled host control {name}" : $"found visible host control {name}");
                    return point;
                }
                catch (ElementNotAvailableException) { /* The panel is switching views. */ }
            }
            Thread.Sleep(100);
        }
        throw new InvalidOperationException(requireEnabled
            ? $"Host control {name} did not become enabled and stable under the pointer."
            : $"Visible {name} not found in the host panel.");
    }).WaitAsync(TimeSpan.FromSeconds(10)).GetAwaiter().GetResult();

    internal static void Require(bool valid, string message)
    {
        if (!valid) throw new InvalidOperationException("FAIL " + message);
        Console.WriteLine("PASS " + message);
    }
}
