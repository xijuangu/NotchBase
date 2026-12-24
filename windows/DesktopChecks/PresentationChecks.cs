using System;
using System.IO;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using NotchBase.Core;
using static NotchBase.Desktop.Program;

namespace NotchBase.Desktop;

internal static class PresentationChecks
{
    private const string Id = "org.example.probe";

    public static void Run(string folder)
    {
        Directory.CreateDirectory(folder);
        var package = Path.Combine(folder, "probe.notchplugin");
        var dll = File.ReadAllBytes(Path.Combine(AppContext.BaseDirectory, "PluginFixture.dll"));
        File.WriteAllBytes(package, PluginFile.Pack(dll, "Example", "1.0.0"));
        using var app = new DesktopHost(new StateStore(folder), testing: true);
        app.Options.ReduceMotion = true;
        app.Start(false);
        app.Workspace.Resize(2);
        for (int i = 0; i < 10; ++i)
        {
            var item = new SharedCard(1, $"example.status{i}", "进度", "Example", 1,
                [new CardItem("copy", "项目", "部署完成")]);
            app.Workspace.Install(app.Workspace.Preview(item));
            app.Workspace.Assign(item.ModuleId, 1);
        }
        app.Extensions.Install(app.Workspace, app.Extensions.Preview(app.Workspace, package), page: 1);
        var panel = app.Panel;
        var surface = panel.Surface;
        Button Launcher() => OverlayChecks.FindButton(surface, "查看计数探针")!;
        app.Options.IslandModules = [Id];
        panel.Refresh();
        Pump();
        Snapshot(surface, "indicator-single.png");
        var single = Launcher();
        double singleWidth = surface.ActualWidth;
        double singleOffset = CenterOffset(single);
        app.Options.IslandModules = [Workspace.Links, Id];
        Require(app.Commit(), "fixed the independent module on the island");
        Pump();
        string? State(string key) => app.Options.ExtensionData[Id].TryGetValue(key, out var value) ? value : null;
        var button = Launcher();
        var label = SettingsChecks.Find<TextBlock>(button).Single(t => t.Text == "0 次");
        double before = surface.ActualWidth;
        var pairedOffset = CenterOffset(button);
        Require(State("visible") == "yes" && !panel.SamplingActive && !panel.ClockActive,
            "the fixed indicator is visible with no host polling");
        app.Extensions.Resume();
        Pump();
        Require(button == Launcher() && label.Text == "已更新", "the existing indicator updates in place");
        Snapshot(surface, "plugin-compact.png");
        Console.WriteLine($"Indicator single {singleWidth:F1} DIP, offsets {singleOffset:F1} / {pairedOffset:F1}, pair {before:F1} → {surface.ActualWidth:F1}");
        Require(Math.Abs(singleOffset) <= 1 && Math.Abs(pairedOffset) <= 1 && Math.Abs(CenterOffset(button)) <= 1,
            "the icon and label are centered together in each native module button");
        Require(singleWidth < 100 && surface.ActualWidth > before,
            "an unsized native indicator fits its short text and grows in place with a longer status");
        var untrimmed = PanelUi.Caption(label.Text, label.FontSize, strong: true);
        VisualTreeHelper.SetRootDpi(untrimmed, VisualTreeHelper.GetDpi(label));
        TextOptions.SetTextFormattingMode(untrimmed, TextFormattingMode.Display);
        untrimmed.Measure(new Size(double.PositiveInfinity, double.PositiveInfinity));
        Require(label.ActualWidth + .5 >= untrimmed.DesiredSize.Width,
            "the new status has room for all its glyphs, not just the old caption width");

        button.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
        Pump();
        var viewport = SettingsChecks.Find<ScrollViewer>(surface).First();
        var increment = OverlayChecks.FindButton(surface, "计数探针加一次")!;
        var y = increment.TranslatePoint(new Point(), viewport).Y;
        Require(panel.Session.Page == 1 && viewport.VerticalOffset > 0 && y >= 0 &&
            y + increment.ActualHeight <= viewport.ActualHeight && State("visible") == "yes",
            "compact click reveals the imported card below the fold");
        increment.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
        viewport.ScrollToTop();
        Pump();
        Require(State("visible") == "no", "fully clipped card pauses updates");
        viewport.ScrollToEnd();
        Pump();
        Require(State("visible") == "yes", "scrolling back restores visible updates");
        panel.Navigate(1);
        Pump();
        Require(State("visible") == "no", "switching pages pauses updates");
        panel.Session.TogglePin();
        app.Extensions.Resume();
        Require(State("allowed") == "no" && panel.Session.Page == 0, "a pinned page rejects automatic reveals");
        panel.Collapse();
        app.Extensions.Resume();
        Pump();
        Require(State("allowed") == "no" && !panel.Session.Expanded && State("visible") == "yes",
            "a passive island shows module updates without accepting an automatic reveal");
        app.Options.Island = false;
        Require(app.Commit(), "disable the island");
        Pump();
        Require(State("visible") == "no", "hidden presentation pauses updates");
        app.Extensions.Resume();
        Pump();
        Require(State("allowed") == "yes" && panel.Session.Page == 1 && panel.Session.Expanded &&
            State("visible") == "yes" && !panel.IsActive, "an idle desktop accepts a reveal without taking focus");
        Console.WriteLine("PASS native indicator updates, navigation, viewport visibility and reveal policy");
    }

    // Compare the outer edges of what the author supplied, not the stretched caption container.
    private static double CenterOffset(Button button)
    {
        var labels = SettingsChecks.Find<TextBlock>(button).Where(t => t.IsVisible).ToArray();
        var icon = labels.Single(t => t.Text == "\uE916");
        var text = labels.Single(t => t != icon);
        double start = icon.TranslatePoint(new Point(), button).X;
        double ink = text.DesiredSize.Width - text.Margin.Left - text.Margin.Right;
        double end = text.TranslatePoint(new Point(ink, 0), button).X;
        return (start + end - button.ActualWidth) / 2;
    }
}
