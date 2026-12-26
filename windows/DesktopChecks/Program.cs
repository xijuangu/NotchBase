using System;
using System.IO;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Threading;
using NotchBase.Core;
using NotchBase.FocusTimer;

namespace NotchBase.Desktop;

internal static class Program
{
    private static readonly string Output = Path.GetFullPath("build/windows/screens");
    internal static FocusTimerModule Focus(DesktopHost host) =>
        host.LayoutProvider(Workspace.Timer) as FocusTimerModule ?? throw new InvalidOperationException("Missing timer");
    internal static bool Sampling(DesktopHost host) =>
        host.LayoutProvider(Workspace.Monitor) is SystemMonitor.SystemMonitorModule { SamplingActive: true };
    internal static bool Ticking(DesktopHost host) => host.Panel.ClockActive ||
        host.LayoutProvider(Workspace.Timer) is FocusTimerModule { ClockActive: true };

    internal static ExtensionCatalog LocalModules(Preferences options)
    {
        var catalog = new ExtensionCatalog(options, () => { }, message => throw new InvalidOperationException(message));
        catalog.Bundle<SystemMonitor.SystemMonitorModule>();
        catalog.Bundle<FocusTimerModule>();
        catalog.Bundle<QuickAccess.QuickAccessModule>();
        return catalog;
    }

    internal static Workspace LocalWorkspace(Preferences options,
        System.Collections.Generic.IEnumerable<ModuleInfo>? extra = null)
    {
        using var catalog = LocalModules(options);
        return new(options, extra, catalog.Bundles);
    }

    [STAThread]
    public static int Main()
    {
        Directory.CreateDirectory(Output);
        string folder = Directory.CreateTempSubdirectory("notchbase-ui-").FullName;
        var app = new Application { ShutdownMode = ShutdownMode.OnExplicitShutdown };
        try
        {
            if (Environment.GetEnvironmentVariable("NOTCHBASE_PERFORMANCE") == "1")
            {
                PerformanceChecks.Run(Path.Combine(folder, "performance"));
                return 0;
            }
            BundledViewChecks.Run();
            PersistenceChecks.Run(Path.Combine(folder, "persistence"));
            SettingsChecks.ModuleEditors(Path.Combine(folder, "module-settings"));
            ModuleActionChecks.Run(Path.Combine(folder, "module-actions"));
            DropChecks.Run();
            PluginChecks.Run(Path.Combine(folder, "plugins"));
            AIQuotaChecks.Run();
            // Each example owns an isolated host. Report all of their failures on the same desktop run.
            bool examplesPassed = true;
            foreach (var (name, run) in new (string, Action<string>)[]
            {
                ("presentation", PresentationChecks.Run), ("indicator-scales", IndicatorChecks.Scales),
                ("hydration", HydrationChecks.Run), ("local-status", LocalStatusChecks.Run),
                ("focus-lab", FocusLabChecks.Run), ("drop-count", ModuleDropChecks.Run),
                ("quota-indicator", IndicatorChecks.Run),
                ("transfer-260", TransferChecks.Legacy), ("transfer", TransferChecks.Run),
                ("compact-notices", CompactNoticeChecks.Run), ("session", SessionChecks.Run),
                ("pages", PagesChecks.Run)
            })
            {
                try { run(Path.Combine(folder, name)); }
                catch (Exception error)
                {
                    examplesPassed = false;
                    Console.Error.WriteLine($"{name}: {error}");
                }
            }
            var disk = new StateStore(folder);
            using var host = new DesktopHost(disk, testing: true);
            host.Workspace.Settings.ReduceMotion = true;
            Require(IslandWindow.PreviewLine(" \n 你好 \t 🐚 \r\n 再见  ") == "你好 🐚 再见", "preview keeps words intact");
            var longPreview = IslandWindow.PreviewLine(new string('字', 95) + "🦊" + new string('x', 60000));
            Require(longPreview.EndsWith("🦊…", StringComparison.Ordinal) && longPreview.Length < 100, "bounded Unicode preview");
            host.Start(true);
            Pump();
            Require(host.Panel.IsVisible && !host.Panel.Session.Expanded && host.Options.Island &&
                host.Options.ClickThrough && host.Options.EdgeWake == EdgeWake.Dwell && host.Options.IslandOpacity == 70 && host.Options.CloseDelay == 250,
                "first launch stays compact waiting for intentional input");
            Focus(host).Clock.SetSeconds(1);
            Focus(host).Clock.Start();
            Focus(host).Refresh();
            PumpFor(1300);
            Require(Focus(host).Clock.Status == TimerStatus.Finished && !host.Panel.Session.Expanded &&
                SettingsChecks.Find<TextBlock>(host.Panel.Surface).Any(t => t.Text == "专注结束") &&
                SettingsChecks.Find<TextBlock>(host.Panel.Surface).Any(t => t.Text == "1 秒"),
                "timer completion shows the phase and duration without taking the user's pointer");
            PumpFor(6200);
            Require(Control<Button>(host.Panel.Surface, "CompactNotice") == null &&
                Control<Border>(host.Panel.Surface, "UnreadNoticeDot") is { IsVisible: true } &&
                SettingsChecks.Find<TextBlock>(host.Panel.Surface).Any(t => t.Text == "完成"),
                "a real dispatcher deadline restores the finished indicator and the pending unread dot");
            Focus(host).Clock.Cancel();
            Focus(host).Refresh();
            Pump();
            OverlayChecks.DisplayCoordinates();
            OverlayChecks.Shortcuts(host, disk);
            host.Panel.Open(0, 5000);
            Pump();
            Require(host.Panel.IsVisible && host.Panel.Session.Page == 0, "first page");
            Require(host.Options.Pages == 1 && host.Workspace.OnPage(0).Select(p => p.Id)
                .SequenceEqual([Workspace.Monitor, Workspace.Timer, Workspace.Links, "dev.notchbase.ai-quota"]),
                "four modules on the first page");
            Require(!host.Panel.Surface.AllowDrop && OverlayChecks.FindButton(host.Panel.Surface, "开始") != null,
                "compact product has no drop target and the timer is ready");
            WaitForSample();
            Snapshot(host.Panel.Surface, "panel.png");
            Require(Sampling(host) && !Ticking(host), "sampling only for visible metrics");
            OverlayChecks.EditorOverPreview(host);
            host.Panel.Open(0, 5000);
            Pump();
            host.Panel.Session.Resize(2);
            host.Workspace.Assign(Workspace.Timer, 1);
            host.Workspace.Assign(Workspace.Links, 1);
            host.Panel.Refresh();
            Pump();
            host.Panel.Navigate(1);
            Pump();
            Require(host.Panel.Session.Page == 1, "navigate");
            Require(!Sampling(host) && !Ticking(host), "ready timer page has no repeating work");
            Snapshot(host.Panel.Surface, "modules.png");
            Focus(host).Clock.Start();
            Focus(host).Refresh();
            Pump();
            Require(Ticking(host), "visible timer refreshes");
            Focus(host).Clock.Pause();
            Focus(host).Refresh();
            Pump();
            Require(!Ticking(host), "paused timer stops refreshing");
            Focus(host).Clock.Cancel();
            Focus(host).Refresh();
            host.TogglePreview(0);
            host.TogglePreview(0);
            Require(!host.Panel.Session.Pinned, "end preview");
            foreach (var file in new[] { "WorldClock", "Markdown", "NotchBase" })
            {
                var card = CardFile.Read(Path.GetFullPath($"Examples/SharedCards/{file}.notchmodule"));
                host.Workspace.Install(host.Workspace.Preview(card));
                host.Workspace.Resize(3);
                host.Workspace.Assign(card.ModuleId, 2);
            }
            host.Commit();
            host.Panel.Open(2, 4000);
            Pump();
            Snapshot(host.Panel.Surface, "cards.png");
            Require(Ticking(host) && !Sampling(host), "visible shared clocks");
            host.Options.Island = false;
            host.Options.Hover = true;
            host.Panel.Collapse();
            Pump();
            Require(!host.Panel.IsVisible, "fully hidden");
            Require(!Ticking(host) && !Sampling(host), "hidden overlay stops all visible updates");
            Require(((Panel)host.Panel.Surface.Child).Children.Count == 0, "hidden panel releases module views");
            OverlayChecks.CollapseAndReopen(host);
            OverlayChecks.PageFooters(host);
            host.Workspace.Settings.Island = true;
            host.Commit();
            Pump();
            WaitForSample();
            Snapshot(host.Panel.Surface, "compact.png");
            Focus(host).Clock.SetSeconds(3625);
            Focus(host).Clock.Start();
            Focus(host).Refresh();
            Pump();
            Require(!Sampling(host) && Ticking(host), "compact timer replaces monitor");
            Snapshot(host.Panel.Surface, "compact-timer.png");
            OverlayChecks.IslandModules(host, Snapshot);
            OverlayChecks.OpenVisibleTimer(host);
            Focus(host).Clock.Pause();
            Focus(host).Refresh();
            Pump();
            Require(!Ticking(host), "compact paused timer does not tick");
            Focus(host).Clock.Cancel();
            Focus(host).Refresh();
            host.Workspace.Settings.Island = false;
            host.Commit();
            var clean = new StateStore(Path.Combine(folder, "clean"));
            using var settingsHost = new DesktopHost(clean, testing: true);
            settingsHost.Options.ReduceMotion = true;
            SettingsChecks.Run(settingsHost, Snapshot);
            SettingsChecks.PreviewFromSamePosition(settingsHost);
            CardChecks.Run(Snapshot);
            EditorChecks.Run(Snapshot);
            Require(examplesPassed, "all independent examples completed");
            Console.WriteLine("PASS WPF panel, settings and snapshots");
            return 0;
        }
        catch (Exception ex)
        {
            Console.Error.WriteLine(ex);
            return 1;
        }
        finally
        {
            app.Shutdown();
            Directory.Delete(folder, true);
        }
    }

    internal static void Pump() => Dispatcher.CurrentDispatcher.Invoke(() => { }, DispatcherPriority.ApplicationIdle);

    private static void WaitForSample() => PumpFor(850);

    internal static void PumpFor(int milliseconds)
    {
        var frame = new DispatcherFrame();
        var timer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(milliseconds) };
        timer.Tick += (_, _) => { timer.Stop(); frame.Continue = false; };
        timer.Start();
        Dispatcher.PushFrame(frame);
        Pump();
    }

    internal static T? Control<T>(DependencyObject root, string id) where T : FrameworkElement =>
        SettingsChecks.Find<T>(root).SingleOrDefault(item => System.Windows.Automation.AutomationProperties.GetAutomationId(item) == id);

    internal static void Require(bool condition, string name)
    {
        if (!condition) throw new InvalidOperationException("Desktop check failed: " + name);
    }

    internal static void Snapshot(FrameworkElement view, string name)
    {
        view.UpdateLayout();
        int width = (int)Math.Ceiling(view.ActualWidth * 2);
        int height = (int)Math.Ceiling(view.ActualHeight * 2);
        Require(width is > 50 and <= 4200 && height is > 20 and <= 3600, $"{name} {width}x{height}");
        // WPF renders the child at its layout offset within the parent. Include the
        // complete canvas, then take the child's exact pixel bounds at the requested DPI.
        var offset = VisualTreeHelper.GetOffset(view);
        var x = Math.Max(0, (int)Math.Round(offset.X * 2));
        var y = Math.Max(0, (int)Math.Round(offset.Y * 2));
        var canvas = new RenderTargetBitmap(width + x, height + y, 192, 192, PixelFormats.Pbgra32);
        canvas.Render(view);
        var image = new CroppedBitmap(canvas, new Int32Rect(x, y, width, height));
        var encoder = new PngBitmapEncoder();
        encoder.Frames.Add(BitmapFrame.Create(image));
        using var file = File.Create(Path.Combine(Output, name));
        encoder.Save(file);
        Console.WriteLine($"Rendered {name}, {width}x{height} at ({x}, {y})");
        if (name == "compact.png")
        {
            var pixels = new byte[width * height * 4];
            image.CopyPixels(pixels, width * 4, 0);
            int lit = 0;
            for (int i = 1; i < pixels.Length; i += 4)
                if (pixels[i] > 100) lit++;
            Require(lit > 100, $"compact island displays foreground content ({lit} pixels)");
        }
    }
}
