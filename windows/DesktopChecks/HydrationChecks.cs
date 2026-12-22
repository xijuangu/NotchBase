using System;
using System.IO;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Threading;
using NotchBase.Core;
using static NotchBase.Desktop.Program;

namespace NotchBase.Desktop;

internal static class HydrationChecks
{
    private const string Id = "org.example.hydration";
    private const string Undo = "撤销上一杯";

    public static void Run(string folder)
    {
        using (var first = new DesktopHost(new StateStore(folder), testing: true))
        {
            first.Options.ReduceMotion = true;
            first.Start(false);
            first.Workspace.Resize(2);
            Install(first, "Hydration-v1.notchplugin", 1);
            first.Options.IslandModules = [Id];
            Require(first.Commit(), "pin the new counter");
            Pump();
            Click(first, "查看喝水计数");
            Require(first.Panel.Session.Page == 1 && OverlayChecks.FindButton(first.Panel.Surface, Undo) == null,
                "the original template opens on page two without undo");
            Require(SettingsChecks.Find<TextBlock>(first.Panel.Surface).Any(t => t.Text == "\uEB42" && t.ActualWidth > 0),
                "the card uses the water drop in the host's icon font");
            for (int count = 1; count <= 3; ++count)
            {
                Click(first, "+1 杯");
                AssertCount(first, count);
            }
            var progress = SettingsChecks.Find<ProgressBar>(first.Panel.Surface).Single();
            Require(progress.Value == 3d / 8 && progress.ActualWidth > 30,
                "the SDK progress bar shows the actual fraction");
            first.Panel.Collapse();
            Pump();
            Require(SettingsChecks.Find<TextBlock>(first.Panel.Surface).Any(t => t.Text == "3/8"),
                "compact state tracks the same counter");
        }

        using (var reopened = new DesktopHost(new StateStore(folder), testing: true))
        {
            reopened.Start(false);
            Pump();
            Click(reopened, "查看喝水计数");
            AssertCount(reopened, 3);
            Require(reopened.ChangeModule(Id, false), "pause the counter before updating");
            Install(reopened, "Hydration-v2.notchplugin", 0);
            Require(reopened.Workspace.Find(Id) is { Page: 1, Active: false }, "update preserves page and switch");
            Require(reopened.ChangeModule(Id, true), "activate the new version");
            reopened.RevealModule(Id);
            Pump();
            AssertCount(reopened, 3);
            Require(OverlayChecks.FindButton(reopened.Panel.Surface, Undo) is { IsEnabled: false },
                "past entries stay intact until a new cup is added");
            Click(reopened, "+1 杯");
            AssertCount(reopened, 4);
            Snapshot(reopened.Panel.Surface, "hydration.png");
            Click(reopened, Undo);
            AssertCount(reopened, 3);
            Require(OverlayChecks.FindButton(reopened.Panel.Surface, Undo) is { IsEnabled: false }, "single undo");
        }
        using var restored = new DesktopHost(new StateStore(folder), testing: true);
        restored.Start(false);
        Pump();
        Click(restored, "查看喝水计数");
        AssertCount(restored, 3);
        restored.Panel.Collapse();
        Pump();
        bool changed = false;
        Application.Current.Dispatcher.BeginInvoke(DispatcherPriority.ApplicationIdle, () =>
        {
            var dialog = Application.Current.Windows.OfType<Window>()
                .FirstOrDefault(w => w.IsVisible && w.Content is ScrollViewer);
            if (dialog == null) return;
            try
            {
                var goal = SettingsChecks.Find<ComboBox>(dialog).Single();
                goal.SelectedItem = 12;
                changed = goal.SelectedItem is 12;
            }
            finally { dialog.Close(); }
        });
        restored.Configure(Id);
        Pump();
        Require(changed && SettingsChecks.Find<TextBlock>(restored.Panel.Surface).Any(t => t.Text == "3/12"),
            "editing a goal must immediately refresh the pinned counter");
        Click(restored, "查看喝水计数");
        AssertCount(restored, 3, 12);
        Require(SettingsChecks.Find<ProgressBar>(restored.Panel.Surface).Single().Value == .25,
            "the card updates its progress to three out of twelve");
        Console.WriteLine("PASS Hydration count 3, restart, disabled upgrade, 4, undo, restart at 3 on page two and goal change");
    }

    private static void Install(DesktopHost host, string name, int page)
    {
        var package = Path.GetFullPath(Path.Combine("build/windows/plugins", name));
        host.Extensions.Install(host.Workspace, host.Extensions.Preview(host.Workspace, package), page);
    }

    private static void AssertCount(DesktopHost host, int value, int goal = 8) =>
        Require(host.Panel.Session.Page == 1 &&
            SettingsChecks.Find<TextBlock>(host.Panel.Surface).Any(t => t.Text == $"{value} / {goal} 杯"),
            $"expect {value} glasses on the second page");

    private static void Click(DesktopHost host, string title)
    {
        var button = OverlayChecks.FindButton(host.Panel.Surface, title);
        Require(button is { IsEnabled: true }, "expected an available " + title);
        button!.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
        Pump();
    }
}
