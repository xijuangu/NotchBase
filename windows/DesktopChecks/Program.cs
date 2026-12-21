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
            var disk = new StateStore(folder);
            using var host = new DesktopHost(disk, testing: true);
            host.Workspace.Settings.ReduceMotion = true;
            host.Start(false);
            host.Panel.Open(0, 5000);
            Pump();
            Require(host.Panel.IsVisible && host.Panel.Session.Page == 0, "first page");
            Snapshot(host.Panel.Surface, "panel.png");
            host.Panel.Navigate(1);
            Pump();
            Require(host.Panel.Session.Page == 1, "navigate");
            Snapshot(host.Panel.Surface, "modules.png");
            host.TogglePreview(0);
            host.TogglePreview(0);
            Require(!host.Panel.Session.Pinned, "end preview");
            host.Shelves.PutText("项目说明\n保留换行与缩进");
            host.Shelves.AddFiles([Path.Combine(folder, "旅行清单.txt"), Path.Combine(folder, "Design")]);
            host.Panel.Open(0, 4000);
            Pump();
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
            host.Workspace.Settings.Island = true;
            host.Commit();
            Pump();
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
        image.Render(view);
        var encoder = new PngBitmapEncoder();
        encoder.Frames.Add(BitmapFrame.Create(image));
        using var file = File.Create(Path.Combine(Output, name));
        encoder.Save(file);
        Console.WriteLine($"Rendered {name}, {width}x{height}");
    }
}
