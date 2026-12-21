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
            var disk = new StateStore(folder);
            using var host = new DesktopHost(disk, testing: true);
            host.Workspace.Settings.ReduceMotion = true;
            Require(IslandWindow.PreviewLine(" \n 你好 \t 🐚 \r\n 再见  ") == "你好 🐚 再见", "preview keeps words intact");
            var longPreview = IslandWindow.PreviewLine(new string('字', 95) + "🦊" + new string('x', 60000));
            Require(longPreview.EndsWith("🦊…", StringComparison.Ordinal) && longPreview.Length < 100, "bounded Unicode preview");
            host.Start(false);
            host.Panel.Open(0, 5000);
            Pump();
            Require(host.Panel.IsVisible && host.Panel.Session.Page == 0, "first page");
            WaitForSample();
            Snapshot(host.Panel.Surface, "panel.png");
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
            Snapshot(host.Panel.Surface, "modules.png");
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
            host.Panel.Collapse();
            Pump();
            Require(!host.Panel.IsVisible, "fully hidden");
            Require(((Panel)host.Panel.Surface.Child).Children.Count == 0, "hidden panel releases module views");
            host.Panel.PreviewTransfer(Workspace.Text);
            Pump();
            Require(host.Panel.Surface.ActualHeight >= 80 && host.Panel.Surface.ActualWidth == bounds.Width,
                "drag prompt covers entire edge target");
            Snapshot(host.Panel.Surface, "drop.png");
            host.Panel.Disarm();
            Pump();
            Require(!host.Panel.IsVisible, "dismissed drop releases the edge");
            host.Workspace.Settings.Island = true;
            host.Commit();
            Pump();
            WaitForSample();
            Snapshot(host.Panel.Surface, "compact.png");
            host.Workspace.Settings.Island = false;
            host.Commit();
            var clean = new StateStore(Path.Combine(folder, "clean"));
            using var settingsHost = new DesktopHost(clean, testing: true);
            SettingsChecks.Run(settingsHost, Snapshot);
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
        var image = new RenderTargetBitmap(width, height, 192, 192, PixelFormats.Pbgra32);
        // Rendering a centered child directly includes its offset within the overlay.
        // Draw its local rectangle so even the narrow, collapsed island is captured.
        var visual = new DrawingVisual();
        using (var target = visual.RenderOpen())
        {
            var bounds = new Rect(view.RenderSize);
            var brush = new VisualBrush(view) { ViewboxUnits = BrushMappingMode.Absolute, Viewbox = bounds };
            target.DrawRectangle(brush, null, bounds);
        }
        image.Render(visual);
        if (name == "compact.png")
        {
            var pixels = new byte[width * height * 4];
            image.CopyPixels(pixels, width * 4, 0);
            int lit = 0;
            for (int i = 1; i < pixels.Length; i += 4)
                if (pixels[i] > 100) lit++;
            Require(lit > 100, "compact island displays foreground content");
        }
        var encoder = new PngBitmapEncoder();
        encoder.Frames.Add(BitmapFrame.Create(image));
        using var file = File.Create(Path.Combine(Output, name));
        encoder.Save(file);
        Console.WriteLine($"Rendered {name}, {width}x{height}");
    }
}
