using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Reflection;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Threading;
using NotchBase.Core;
using NotchBase.SDK;

namespace NotchBase.Desktop;

internal static class HostProbe
{
    private const string Counter = "org.example.counter";
    private const string Timer = "org.example.focus-lab";
    private const string Quota = "dev.notchbase.ai-quota";
    private const string CounterHash = "2d0d0ccc09b62b841c4c9b5e0262726b67f0e9d59ac20380250906f2d9a258fa";

    [STAThread]
    private static int Main(string[] args)
    {
        var app = new Application { ShutdownMode = ShutdownMode.OnExplicitShutdown };
        try
        {
            bool baseline = args[0] == "baseline";
            var assembly = typeof(DesktopHost).Assembly;
            var version = assembly.GetName().Version!.ToString(3);
            Require(version == args[1] && assembly.GetCustomAttributes<AssemblyMetadataAttribute>()
                .Any(a => a is { Key: "Distribution", Value: "Standard" }), "expected standard host");
            foreach (var type in new[] { "IModulePresentation", "ModuleUI" })
                Require((typeof(INotchModule).Assembly.GetType("NotchBase.SDK." + type) == null) == baseline,
                    "each host uses its own SDK: " + type);
            Console.WriteLine($"Testing {args[0]} NotchBase {version} with its own SDK");

            var disk = new StateStore(args[2]);
            using var host = new DesktopHost(disk, testing: true);
            host.Start(false);
            if (args[0] is "quota-install" or "quota-upgrade" or "quota-reopen")
                VerifyQuota(host, disk, args[0], args[3], args[4]);
            else if (baseline) Prepare(host, disk, args[3], args[4]);
            else VerifyUpgrade(host, disk);
            Require(disk.RecoveryNotices.Count == 0, "both hosts read the profile without repairs");
            return 0;
        }
        catch (Exception error)
        {
            Console.Error.WriteLine(error);
            return 1;
        }
        finally { app.Shutdown(); }
    }

    private static void VerifyQuota(DesktopHost host, StateStore disk, string stage, string package, string update)
    {
        if (stage == "quota-reopen")
        {
            Require(host.Options.Order.Single(p => p.Id == Quota) is { Enabled: false, Removed: false, Imported: true },
                "the upgraded copy stays disabled after a full restart");
            Require(host.ChangeModule(Quota, true), "re-enable without another import");
            CheckQuota(host, disk, update);
            Console.WriteLine("PASS AI quota keeps the upgraded package and manual refresh after restart and re-enable");
            return;
        }
        if (stage == "quota-install")
        {
            host.Options.ReduceMotion = true;
            host.Panel.Session.Resize(3);
            Require(host.Commit(), "prepare three pages for the independent module");
            var error = Import(host, package);
            Require(error == null, "approval on the minimum supported host " + error);
            try
            {
                PluginFile.Read(update);
                throw new InvalidOperationException("An old host accepted the settings API before it was available");
            }
            catch (InvalidDataException expected) when (expected.Message.Contains("2.9.0")) { }
            CheckQuota(host, disk, package, empty: true);
            SetQuotaPreferences(host);
            CheckQuota(host, disk, package);
            Console.WriteLine("PASS AI quota 1.1.0 on 2.7.0 and safe refusal of the 2.9.0 API");
            return;
        }
        CheckQuota(host, disk, package);
        Require(Import(host, update, updating: true) == null, "upgrade the approved copy using the public settings API");
        CheckQuota(host, disk, update);
        Require(host.ChangeModule(Quota, false), "disable the upgraded module before restarting");
        Console.WriteLine("PASS AI quota keeps the account, manual refresh and page across host and package upgrades");
    }

    private static void SetQuotaPreferences(DesktopHost host) => Dialog(() => host.Configure(Quota), window =>
    {
        T Field<T>(string name) where T : FrameworkElement =>
            Find<T>(window).Single(c => AutomationProperties.GetName(c) == name);

        // Keep the fixture offline. Pick manual refresh before returning to the dispatcher.
        Field<ComboBox>("服务").SelectedItem = "自定义 API";
        Field<TextBox>("账户名称").Text = "升级样例";
        Field<TextBox>("查询地址").Text = "https://quota.invalid/balance";
        Field<TextBox>("结果字段").Text = "data.remaining";
        Require(Equals(Field<ComboBox>("认证方式").SelectedItem, "无需认证"), "synthetic account needs no key");
        Field<Button>("保存").RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
        Field<ComboBox>("自动刷新").SelectedItem = "手动";
    });

    private static void CheckQuota(DesktopHost host, StateStore disk, string package, bool empty = false)
    {
        var saved = disk.Load();
        Require(host.IsPlugin(Quota) && host.HasCustomSettings(Quota) &&
            saved.Plugins[Quota].Info.PackageHash == PluginFile.Read(package).Info.PackageHash &&
            saved.Order.Single(p => p.Id == Quota) is { Page: 2, Enabled: true, Imported: true, Removed: false },
            "one approved copy of AI quota remains on page three");
        host.Panel.Open(2);
        Dispatcher.CurrentDispatcher.Invoke(() => { }, DispatcherPriority.ApplicationIdle);
        var panel = host.Panel.Surface;
        panel.UpdateLayout();
        if (empty)
            Require(Find<Button>(panel).Count(b => AutomationProperties.GetName(b) == "添加账户") == 1,
                "independent AI quota offers its offline account editor");
        else
            Require(Find<Button>(panel).Count(b => AutomationProperties.GetName(b) == "紧凑指示显示 升级样例") == 1 &&
                Find<TextBlock>(panel).Any(t => t.Text == "手动"),
                "the installed card displays the original account and manual refresh setting");
        host.Panel.Collapse();
    }

    private static void Prepare(DesktopHost host, StateStore disk, string counter, string timer)
    {
        var sample = PluginFile.Read(timer).Info;
        Require(PluginFile.Read(counter).Info.PackageHash == CounterHash && sample.Id == Timer,
            "frozen v2.2.2 Counter and separately built FocusLab");
        host.Options.ReduceMotion = true;
        host.Options.IslandOpacity = 60;
        host.Panel.Session.Resize(3);
        Require(host.Commit(), "custom layout");
        Require(Import(host, counter) == null && host.HasCustomSettings(Counter), "v2.2.2 installed Counter");
        SetGoal(host, 12);
        Increment(host, 1);
        var original = disk.Load().Plugins[Counter];

        // C03. Exercise the published old host's own alert after explicit approval.
        string? alert = Import(host, timer);
        Console.WriteLine("C03  v2.2.2 after approving FocusLab  " + (alert ?? "no alert"));
        var after = disk.Load();
        Require(!string.IsNullOrWhiteSpace(alert) && !host.IsPlugin(Timer) && host.Workspace.Find(Timer) == null &&
            !after.Plugins.ContainsKey(Timer) && !after.ExtensionData.ContainsKey(Timer) &&
            !File.Exists(Path.Combine(disk.DirectoryPath, "Plugins", sample.PackageHash + ".notchplugin")) &&
            after.Plugins[Counter] == original && after.ExtensionData[Counter]["count"] == "1" &&
            after.ExtensionData[Counter]["goal"] == "12" && after.IslandOpacity == 60,
            "C03 rejected the new API while keeping existing approval and settings");
        Increment(host, 2);
        Console.WriteLine("PASS C03  old host rejected the new module at startup and kept Counter usable");

        host.Panel.Collapse();
        CaptureCounter(host, baseline: true);
        Require(host.ChangeModule(Counter, false), "disable the old module");
        CheckProfile(disk.Load(), enabled: false, count: "2");
        Console.WriteLine("C01  saved v2.2.2 Counter disabled on page 3 with count 2 and goal 12");
    }

    private static void VerifyUpgrade(DesktopHost host, StateStore disk)
    {
        CheckProfile(host.Options, enabled: false, count: "2");
        var original = host.Options.Plugins[Counter];
        Require(!host.HasCustomSettings(Counter) && host.ChangeModule(Counter, true) && host.HasCustomSettings(Counter),
            "C01 original switch and re-enable without reimport");
        CaptureCounter(host, baseline: false);
        Increment(host, 3);
        var after = disk.Load();
        CheckProfile(after, enabled: true, count: "3");
        Require(after.Plugins[Counter].Proof == original.Proof && disk.ReadPlugin(original.Info).Info == original.Info,
            "C01 unchanged approval and package");
        Console.WriteLine("PASS C01  candidate reused v2.2.2 approval, page, switch, preferences and live Counter");
    }

    private static void CheckProfile(Preferences settings, bool enabled, string count)
    {
        var item = settings.Order.Single(p => p.Id == Counter);
        Require(settings.Pages == 3 && settings.IslandOpacity == 60 && settings.ReduceMotion &&
            item.Page == 2 && !item.Removed && item.Enabled == enabled && item.Imported &&
            settings.ExtensionData[Counter]["goal"] == "12" && settings.ExtensionData[Counter]["count"] == count &&
            settings.Plugins[Counter].Info is { PackageHash: CounterHash, Version: "1.0.0" },
            "C01 exact frozen Counter, placement, switch, data and app preferences");
    }

    private static void CaptureCounter(DesktopHost host, bool baseline)
    {
        // Compare the same active installation immediately before disable and after re-enable.
        CheckProfile(host.Options, enabled: true, count: "2");
        Dialog(() => host.InspectPlugin(Counter), window =>
        {
            Require(window is PluginReviewWindow { IsVisible: true, Trusted: false } &&
                Find<TextBlock>(window).Any(t => t.IsVisible && t.Text == "随手计数") &&
                Find<TextBlock>(window).Any(t => t.IsVisible && t.Text.Contains("1.0.0") && t.Text.Contains("已安装")),
                "installed Counter 1.0.0 information is visible");
            Require(!Find<CheckBox>(window).Any(c => AutomationProperties.GetAutomationId(c) == "TrustPlugin") &&
                !Find<Button>(window).Any(b => AutomationProperties.GetAutomationId(b) == "ConfirmPlugin"),
                "inspecting an installed module never requests consent");
            bool diagnostics = Find<Button>(window).Any(b => b.IsVisible && AutomationProperties.GetAutomationId(b) == "CopyDiagnostic");
            Require(diagnostics == !baseline, "only the candidate offers diagnostic copying");
            Snapshot((FrameworkElement)window.Content, baseline ? "compat-baseline.png" : "compat-candidate.png");
        });
    }

    private static void Snapshot(FrameworkElement view, string name)
    {
        // Match DesktopChecks at 2x, including the content's layout offset but no desktop pixels.
        view.UpdateLayout();
        int width = (int)Math.Ceiling(view.ActualWidth * 2);
        int height = (int)Math.Ceiling(view.ActualHeight * 2);
        Require(width is > 50 and <= 4200 && height is > 20 and <= 3600, $"{name} {width}x{height}");
        var offset = VisualTreeHelper.GetOffset(view);
        int x = Math.Max(0, (int)Math.Round(offset.X * 2));
        int y = Math.Max(0, (int)Math.Round(offset.Y * 2));
        var canvas = new RenderTargetBitmap(width + x, height + y, 192, 192, PixelFormats.Pbgra32);
        canvas.Render(view);
        var image = new CroppedBitmap(canvas, new Int32Rect(x, y, width, height));
        var encoder = new PngBitmapEncoder();
        encoder.Frames.Add(BitmapFrame.Create(image));
        var output = Directory.CreateDirectory("build/windows/screens");
        using var file = File.Create(Path.Combine(output.FullName, name));
        encoder.Save(file);
        Console.WriteLine($"Rendered {name}, {width}x{height}");
    }

    private static string? Import(DesktopHost host, string path, bool updating = false)
    {
        bool approved = false;
        try
        {
            Dialog(() => host.ImportModule(path), window =>
            {
                T Control<T>(string id) where T : FrameworkElement =>
                    Find<T>(window).Single(c => AutomationProperties.GetAutomationId(c) == id);
                var trust = Control<CheckBox>("TrustPlugin");
                var confirm = Control<Button>("ConfirmPlugin");
                Require(trust.IsChecked == false && !confirm.IsEnabled, "untrusted by default");
                if (!updating) Control<ComboBox>("ImportPage").SelectedIndex = 2;
                trust.IsChecked = true;
                Require(confirm.IsEnabled, "explicit approval");
                confirm.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
                approved = true;
            });
            return null;
        }
        catch (InvalidOperationException alert) when (approved)
        {
            // DesktopHost.Alert surfaces the original message as an exception in testing mode.
            return alert.Message;
        }
    }

    private static void SetGoal(DesktopHost host, int goal) => Dialog(() => host.Configure(Counter), window =>
    {
        var choice = Find<ComboBox>(window).Single(c => c.Name == "Goal");
        Require(Equals(choice.SelectedItem, 8), "original default goal");
        choice.SelectedItem = goal;
    });

    private static void Increment(DesktopHost host, int count)
    {
        host.RevealModule(Counter);
        Dispatcher.CurrentDispatcher.Invoke(() => { }, DispatcherPriority.ApplicationIdle);
        var panel = host.Panel.Surface;
        Require(host.Panel.Session.Page == 2 && Find<TextBlock>(panel).Any(t => t.Text == $"{count - 1} / 12 次"),
            "Counter renders its stored count and custom goal on the assigned page");
        Find<Button>(panel).Single(b => b.Name == "Increment").RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
        Require(host.Options.ExtensionData[Counter]["count"] == count.ToString(), "original DLL handles input");
    }

    private static void Dialog(Action show, Action<Window> interact)
    {
        var before = Application.Current.Windows.OfType<Window>().ToHashSet();
        Exception? failure = null;
        bool visited = false;
        Dispatcher.CurrentDispatcher.InvokeAsync(() =>
        {
            var window = Application.Current.Windows.OfType<Window>().FirstOrDefault(w => w.IsVisible && !before.Contains(w));
            if (window == null) return;
            try
            {
                window.UpdateLayout();
                interact(window);
                visited = true;
            }
            catch (Exception error) { failure = error; }
            finally { if (window.IsVisible) window.Close(); }
        }, DispatcherPriority.Background);
        show();
        if (failure != null) throw new Exception("Could not exercise the desktop dialog", failure);
        Require(visited, "expected desktop dialog");
    }

    private static IEnumerable<T> Find<T>(DependencyObject root) where T : FrameworkElement
    {
        if (root is T control) yield return control;
        for (int i = 0; i < VisualTreeHelper.GetChildrenCount(root); i++)
            foreach (var child in Find<T>(VisualTreeHelper.GetChild(root, i))) yield return child;
    }

    private static void Require(bool success, string check)
    {
        if (!success) throw new InvalidOperationException("Compatibility check failed: " + check);
    }
}
