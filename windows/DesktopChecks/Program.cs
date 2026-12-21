using System;
using System.IO;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Threading;
using NotchBase.Core;

namespace NotchBase.Desktop;

internal static class Program
{
    private static readonly string Output = Path.GetFullPath("build/windows/screens");
    [STAThread]
    public static int Main()
    {
        Directory.CreateDirectory(Output);
        string folder = Directory.CreateTempSubdirectory("notchbase-ui-").FullName;
        var app = new Application { ShutdownMode = ShutdownMode.OnExplicitShutdown };
        try
        {
            PersistenceChecks.Run(Path.Combine(folder, "persistence"));
            DropChecks.Run();
            var disk = new StateStore(folder);
            using var host = new DesktopHost(disk, testing: true);
            host.Workspace.Settings.ReduceMotion = true;
            Require(IslandWindow.PreviewLine(" \n 你好 \t 🐚 \r\n 再见  ") == "你好 🐚 再见", "preview keeps words intact");
            var longPreview = IslandWindow.PreviewLine(new string('字', 95) + "🦊" + new string('x', 60000));
            Require(longPreview.EndsWith("🦊…", StringComparison.Ordinal) && longPreview.Length < 100, "bounded Unicode preview");
            host.Start(false);
            OverlayChecks.DisplayCoordinates();
            host.Panel.Open(0, 5000);
            Pump();
            Require(host.Panel.IsVisible && host.Panel.Session.Page == 0, "first page");
            WaitForSample();
            Snapshot(host.Panel.Surface, "panel.png");
            Require(host.Panel.SamplingActive && !host.Panel.ClockActive, "sampling only for visible metrics");
            OverlayChecks.EditorOverPreview(host);
            host.Panel.Open(0, 5000);
            Pump();
            var bounds = host.Panel.Surface.RenderSize;
            host.Panel.PreviewTransfer(Workspace.Files);
            Pump();
            Require(host.Panel.Surface.RenderSize == bounds, "drag prompt keeps the whole expanded drop zone");
            Snapshot(host.Panel.Surface, "drop-expanded.png");
            host.Panel.Disarm();
            Pump();
            Require(host.Panel.Session.Expanded && !host.Panel.Interacting, "cancelling drop keeps the open panel");
            host.Panel.Navigate(1);
            Pump();
            Require(host.Panel.Session.Page == 1, "navigate");
            Require(!host.Panel.SamplingActive && !host.Panel.ClockActive, "ready timer page has no repeating work");
            Snapshot(host.Panel.Surface, "modules.png");
            host.Timer.Start();
            host.RefreshTimer();
            Pump();
            Require(host.Panel.ClockActive, "visible timer refreshes");
            host.Timer.Pause();
            host.RefreshTimer();
            Pump();
            Require(!host.Panel.ClockActive, "paused timer stops refreshing");
            host.Timer.Cancel();
            host.RefreshTimer();
            host.TogglePreview(0);
            host.TogglePreview(0);
            Require(!host.Panel.Session.Pinned, "end preview");
            host.Shelves.PutText("项目说明\n保留换行与缩进");
            var travel = Directory.CreateDirectory(Path.Combine(folder, "旅行计划")).FullName;
            var packing = Path.Combine(travel, "旅行清单.txt");
            File.WriteAllText(packing, "充电线");
            host.Shelves.AddFiles([packing, Directory.CreateDirectory(Path.Combine(travel, "Design")).FullName]);
            host.Panel.Open(0, 4000);
            Pump();
            WaitForSample();
            Snapshot(host.Panel.Surface, "shelves.png");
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
            Require(host.Panel.ClockActive && !host.Panel.SamplingActive, "visible shared clocks");
            host.Panel.Collapse();
            Pump();
            Require(!host.Panel.IsVisible, "fully hidden");
            Require(!host.Panel.ClockActive && !host.Panel.SamplingActive, "hidden overlay stops all visible updates");
            Require(((Panel)host.Panel.Surface.Child).Children.Count == 0, "hidden panel releases module views");
            host.Panel.PreviewTransfer(Workspace.Text);
            Pump();
            Require(host.Panel.Surface.ActualHeight >= 80 && host.Panel.Surface.ActualWidth == bounds.Width,
                "drag prompt covers entire edge target");
            Snapshot(host.Panel.Surface, "drop.png");
            OverlayChecks.DismissTransfer(host);
            OverlayChecks.PageFooters(host);
            host.Workspace.Settings.Island = true;
            host.Commit();
            Pump();
            WaitForSample();
            Snapshot(host.Panel.Surface, "compact.png");
            host.Timer.SetSeconds(3625);
            host.Timer.Start();
            host.RefreshTimer();
            Pump();
            Require(!host.Panel.SamplingActive && host.Panel.ClockActive, "compact timer replaces monitor");
            Snapshot(host.Panel.Surface, "compact-timer.png");
            OverlayChecks.OpenVisibleTimer(host);
            host.Timer.Pause();
            host.RefreshTimer();
            Pump();
            Require(!host.Panel.ClockActive, "compact paused timer does not tick");
            host.Timer.Cancel();
            host.RefreshTimer();
            host.Workspace.Settings.Island = false;
            host.Commit();
            var clean = new StateStore(Path.Combine(folder, "clean"));
            using var settingsHost = new DesktopHost(clean, testing: true);
            SettingsChecks.Run(settingsHost, Snapshot);
            SettingsChecks.PreviewFromSamePosition(settingsHost);
            CardChecks.Run(Snapshot);
            EditorChecks.Run(Snapshot);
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

    private static void WaitForSample()
    {
        // Capture a real CPU delta, which needs two reads, without blocking the UI thread.
        var frame = new DispatcherFrame();
        var timer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(850) };
        timer.Tick += (_, _) => { timer.Stop(); frame.Continue = false; };
        timer.Start();
        Dispatcher.PushFrame(frame);
        Pump();
    }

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
