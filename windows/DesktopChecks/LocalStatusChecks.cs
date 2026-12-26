using System;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Threading;
using NotchBase.Core;
using static NotchBase.Desktop.Program;

namespace NotchBase.Desktop;

internal static class LocalStatusChecks
{
    private const string Id = "org.example.local-status";

    public static void Run(string folder)
    {
        Directory.CreateDirectory(folder);
        var file = Path.Combine(folder, "demo.json");
        var quota = File.ReadAllText("Examples/LocalStatus/Quota.json");
        File.Copy("Examples/LocalStatus/Services.json", file);
        var package = Path.GetFullPath("build/windows/plugins/LocalStatus.notchplugin");
        using (var host = new DesktopHost(new StateStore(folder), testing: true))
        {
            host.Options.ReduceMotion = true;
            host.Start(false);
            host.Workspace.Resize(2);
            // Synthetic selection keeps this test independent of system file-picker permissions.
            host.Options.ExtensionData[Id] = new() { ["source"] = file };
            host.Extensions.Install(host.Workspace, host.Extensions.Preview(host.Workspace, package), page: 1);

            // Open before pinning so the first measurement only has the loading message.
            host.Panel.Open(1);
            WaitFor(host, "暂不可用");
            var surface = host.Panel.Surface;
            var footer = SettingsChecks.Find<TextBlock>(surface).Single(t => t.Text.StartsWith("更新于 ", StringComparison.Ordinal));
            double bottom = footer.TranslatePoint(new Point(0, footer.ActualHeight), surface).Y;
            double fullHeight = surface.ActualHeight;
            Require(footer.ActualHeight > 0 && bottom <= fullHeight + 1,
                $"async report must fit in the panel (footer bottom {bottom}, panel height {fullHeight})");

            var refresh = OverlayChecks.FindButton(surface, "刷新");
            File.WriteAllText(file, quota);
            Click(host, "刷新");
            WaitFor(host, "18:00");
            Require(surface.ActualHeight < fullHeight && refresh == OverlayChecks.FindButton(surface, "刷新"),
                "a shorter report shrinks the panel without replacing the card");
            host.Panel.Collapse();

            host.Options.IslandModules = [Id];
            Require(host.Commit(), "pin local data card");
            WaitFor(host, "36%");
            Click(host, "查看本地状态");
            WaitFor(host, "开发额度");
            Require(host.Panel.Session.Page == 1, "open local data on page two");
            Snapshot(host.Panel.Surface, "local-quota.png");

            File.WriteAllText(file, "{");
            Click(host, "刷新");
            WaitFor(host, "请检查数据格式");
            Require(HasText(host, "36%") && HasText(host, "上次有效数据"), "clearly marked previous value");
            File.Delete(file);
            Click(host, "刷新");
            WaitFor(host, "找不到所选文件");
            File.Copy("Examples/LocalStatus/Services.json", file);
            Click(host, "刷新");
            WaitFor(host, "运行正常");
            Require(HasText(host, "暂不可用") && !HasText(host, "上次有效数据"), "partial failure keeps valid rows");
            Snapshot(host.Panel.Surface, "local-services.png");
            host.Panel.Collapse();
            WaitFor(host, "有异常");

            host.Options.Island = false;
            Require(host.Commit(), "hide local data");
            Pump();
            File.WriteAllText(file, quota.Replace("36", "0", StringComparison.Ordinal));
            host.Options.Island = true;
            Require(host.Commit(), "restore local data");
            WaitFor(host, "0%");
        }
        using var reopened = new DesktopHost(new StateStore(folder), testing: true);
        reopened.Start(false);
        WaitFor(reopened, "0%");
        bool cleared = false;
        Application.Current.Dispatcher.BeginInvoke(DispatcherPriority.ApplicationIdle, () =>
        {
            var dialog = Application.Current.Windows.OfType<Window>()
                .FirstOrDefault(w => w.IsVisible && w.Content is ScrollViewer);
            if (dialog == null) return;
            try
            {
                if (dialog.Title == "本地状态设置 · NotchBase" && OverlayChecks.FindButton(dialog, "清除选择") is { IsEnabled: true } button)
                {
                    button.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
                    cleared = !button.IsEnabled;
                }
            }
            finally { dialog.Close(); }
        });
        reopened.Configure(Id);
        Require(cleared && File.Exists(file), "clear the selection without modifying the file");
        WaitFor(reopened, "未选文件");
        Console.WriteLine("PASS LocalStatus compact, reveal, failure, recovery, hidden change, restart and clear");
    }

    private static bool HasText(DesktopHost host, string value) =>
        SettingsChecks.Find<TextBlock>(host.Panel.Surface).Any(t => t.Text.Contains(value, StringComparison.Ordinal));

    private static void WaitFor(DesktopHost host, string value)
    {
        var elapsed = Stopwatch.StartNew();
        do { PumpFor(35); } while (!HasText(host, value) && elapsed.ElapsedMilliseconds < 4000);
        Require(HasText(host, value), "expected local data " + value);
    }

    private static void Click(DesktopHost host, string title)
    {
        var button = OverlayChecks.FindButton(host.Panel.Surface, title);
        Require(button is { IsEnabled: true }, "missing action " + title);
        button!.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
        Pump();
    }
}
