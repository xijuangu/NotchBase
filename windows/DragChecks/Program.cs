using System;
using System.Diagnostics;
using System.IO;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Automation;
using System.Linq;
using System.Text.Json;
using Point = System.Drawing.Point;

namespace NotchBase.DragChecks;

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
            string.IsNullOrEmpty(Env("RUNNER_TEMP")) || args.Length != 1)
        {
            Console.Error.WriteLine("DragChecks only runs on an isolated GitHub-hosted Windows runner.");
            return 2;
        }
        bool example = args[0] == "--example";
        bool island = args[0] == "--island";
        var exe = Path.Combine(Env("GITHUB_WORKSPACE")!, "build", "windows", example ? "personal" : "publish", "NotchBase.exe");
        var profile = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "NotchBase");
        string[] records = ["settings.json", "text-shelf.json", "file-shelf.json"];
        if (!File.Exists(exe) || !example && !island && !Path.GetFullPath(args[0]).Equals(exe, StringComparison.OrdinalIgnoreCase) ||
            Process.GetProcessesByName("NotchBase").Length != 0 || records.Any(f => File.Exists(Path.Combine(profile, f))))
        {
            Console.Error.WriteLine("Expected a published host, clean settings and no running NotchBase instance.");
            return 2;
        }
        if (!Pointer.TryOpen(out var mouse, out var reason))
        {
            Console.WriteLine($"::warning::SKIP real mouse drag — {reason}");
            return NoDesktop;
        }

        using var pointer = mouse!;
        if (example) return ExerciseCounter(pointer, exe, Path.Combine(profile, "settings.json"));
        try
        {
            if (island) IslandChecks.Run(pointer, exe, profile);
            else
            {
                ExerciseStandard(pointer, exe, profile, records);
                LongPathChecks.Run(pointer, exe, profile);
            }
            return 0;
        }
        catch (Exception e)
        {
            Console.Error.WriteLine(e);
            return 1;
        }
    }

    private static void ExerciseStandard(Pointer pointer, string exe, string profile, string[] records)
    {
        var folder = Directory.CreateDirectory(Path.Combine(Env("RUNNER_TEMP")!, "nb-drag-" + Guid.NewGuid().ToString("N")));
        using var host = new Process { StartInfo = new ProcessStartInfo(exe, "--startup") { UseShellExecute = false } };
        var started = false;
        try
        {
            string[] files = [Path.Combine(folder.FullName, "第一份 draft.txt"), Path.Combine(folder.FullName, "second.txt")];
            foreach (var f in files) File.WriteAllText(f, Path.GetFileName(f));
            const string sample = "会议纪要\r\n\t第一项\r\n    待确认  ";
            using var fixture = new DropFixture(files, sample);
            var source = fixture.Location.WaitAsync(TimeSpan.FromSeconds(10)).GetAwaiter().GetResult();
            pointer.Move(source);
            started = host.Start();
            Require(started && host.WaitForInputIdle(15000) && !host.HasExited, "published host started");
            // Observe the shipped process in hidden mode. Avoid a threshold tied to VM load.
            Thread.Sleep(1800);
            var startCpu = host.TotalProcessorTime;
            var interval = Stopwatch.StartNew();
            Thread.Sleep(5000);
            host.Refresh();
            var cpu = host.TotalProcessorTime - startCpu;
            Console.WriteLine($"HIDDEN: {interval.Elapsed.TotalSeconds:F2} s, CPU {cpu.TotalMilliseconds:F2} ms, working set {host.WorkingSet64 / 1048576.0:F1} MiB");
            var target = pointer.Top;
            var shelf = Path.Combine(profile, "file-shelf.json");

            int[] prompt = [];
            DragIn(pointer, fixture, source, target, "file", fixture.FilesSent,
                beforeRelease: () => prompt = IslandChecks.PromptPixels(target));
            Require(SpinWait.SpinUntil(() => File.Exists(shelf), 5000), "drop reached the file shelf");
            VerifyShelf(shelf, files);

            pointer.Move(source);
            Thread.Sleep(1200);
            bool cleanOpen = IslandChecks.ObserveReopen(pointer, prompt);
            var item = FindControl(host.Id, Path.GetFileName(files[0]), "FileShelfItem-0");
            pointer.Slide(target, item);
            pointer.Press(item);
            try
            {
                pointer.Slide(item, source);
                Thread.Sleep(200);
            }
            finally { pointer.Release(); }
            var received = fixture.Received.WaitAsync(TimeSpan.FromSeconds(5)).GetAwaiter().GetResult();
            Require(received.SequenceEqual(files.Take(1), StringComparer.OrdinalIgnoreCase), "dragged first file to external window");
            Thread.Sleep(300);
            VerifyShelf(shelf, files);

            // Pin the expanded panel before returning to the external source. Use the bottom
            // card's visible button as a DPI-independent anchor, well below the edge prompt.
            pointer.Move(target);
            Thread.Sleep(1000);
            pointer.Press(FindControl(host.Id, "固定面板"));
            pointer.Release();
            FindControl(host.Id, "取消固定");
            var lower = new Point(target.X, FindControl(host.Id, "新建").Y);
            Require(lower.Y > item.Y, $"text target {lower} below the first file row {item}");
            DragIn(pointer, fixture, source, lower, "UnicodeText", fixture.TextSent);
            var textShelf = Path.Combine(profile, "text-shelf.json");
            Require(SpinWait.SpinUntil(() => File.Exists(textShelf), 5000), "drop reached the text shelf");
            var saved = JsonSerializer.Deserialize<string[]>(File.ReadAllBytes(textShelf));
            Require(saved is [sample], "text shelf preserved Chinese, CRLF, tabs and spaces exactly");
            VerifyShelf(shelf, files);
            Require(files.All(f => File.ReadAllText(f) == Path.GetFileName(f)) && !host.HasExited, "originals intact and host running");
            Require(cleanOpen, "normal hover never replays the previous file drop prompt");
        }
        finally
        {
            if (started && !host.HasExited)
            {
                host.Kill();
                host.WaitForExit(5000);
            }
            foreach (var name in records) File.Delete(Path.Combine(profile, name));
            folder.Delete(true);
        }
    }

    internal static void DragIn(Pointer pointer, DropFixture fixture, Point source, Point destination,
        string format, Task<DragDropEffects> sent, DragDropEffects expected = DragDropEffects.Copy,
        Action? beforeRelease = null)
    {
        pointer.Press(source);
        try
        {
            Require(fixture.Started.Wait(5000), $"external window started its OLE {format} drag");
            pointer.Slide(source, destination);
            // Force repeated hit tests while the host changes to its drop prompt.
            for (int i = 0; i < 7; i++)
            {
                Thread.Sleep(105);
                pointer.Move(new Point(destination.X + i % 2, destination.Y));
            }
            beforeRelease?.Invoke();
        }
        finally { pointer.Release(); }
        var effect = sent.WaitAsync(TimeSpan.FromSeconds(5)).GetAwaiter().GetResult();
        Require(effect == expected, $"{format} source received {expected} (actual {effect})");
    }

    private static void VerifyShelf(string path, string[] expected)
    {
        var files = JsonSerializer.Deserialize<string[]>(File.ReadAllBytes(path));
        Require(files != null && files.SequenceEqual(expected, StringComparer.OrdinalIgnoreCase),
            "ordered file shelf persisted both files");
    }

    // Exercise the compiled personal app twice, independent of the SDK unit-test host.
    private static int ExerciseCounter(Pointer pointer, string exe, string settings)
    {
        try
        {
            var top = pointer.Top;
            foreach (var count in new[] { "1", "2" })
            {
                pointer.Move(new Point(top.X, top.Y + 140));
                using var app = Process.Start(new ProcessStartInfo(exe, "--startup") { UseShellExecute = false })!;
                try
                {
                    Require(app.WaitForInputIdle(15000) && !app.HasExited, "example personal build starts");
                    pointer.Move(top);
                    Thread.Sleep(1000);
                    var button = FindControl(app.Id, "加一次");
                    pointer.Slide(top, button);
                    pointer.Press(button);
                    pointer.Release();
                    Require(SpinWait.SpinUntil(() => SavedCount() == count, 5000),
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

        string? SavedCount()
        {
            try
            {
                using var doc = JsonDocument.Parse(File.ReadAllBytes(settings));
                return doc.RootElement.GetProperty("ExtensionData").GetProperty("org.example.counter")
                    .GetProperty("count").GetString();
            }
            catch (IOException) { return null; }
        }
    }

    internal static Point FindControl(int process, string name, string? id = null) => Task.Run(() =>
    {
        // UI Automation runs on a worker so neither WPF message loop is blocked.
        var root = new PropertyCondition(AutomationElement.ProcessIdProperty, process);
        var row = id == null ? new PropertyCondition(AutomationElement.NameProperty, name)
            : new PropertyCondition(AutomationElement.AutomationIdProperty, id);
        for (int i = 0; i < 20; i++)
        {
            foreach (AutomationElement window in AutomationElement.RootElement.FindAll(TreeScope.Children, root))
            {
                try
                {
                    var item = window.FindFirst(TreeScope.Descendants, row);
                    if (item == null) continue;
                    var bounds = item.Current.BoundingRectangle;
                    if (bounds.IsEmpty || item.Current.IsOffscreen) continue;
                    Require(item.Current.Name == name, $"found visible host control {name}");
                    return new Point((int)(bounds.Left + bounds.Width / 2), (int)(bounds.Top + bounds.Height / 2));
                }
                catch (ElementNotAvailableException) { /* The panel is switching views. */ }
            }
            Thread.Sleep(100);
        }
        throw new InvalidOperationException($"Visible {id ?? name} not found in the host panel.");
    }).WaitAsync(TimeSpan.FromSeconds(10)).GetAwaiter().GetResult();

    internal static void Require(bool valid, string message)
    {
        if (!valid) throw new InvalidOperationException("FAIL " + message);
        Console.WriteLine("PASS " + message);
    }
}
