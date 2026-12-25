using System;
using System.IO;
using System.Linq;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Media;
using NotchBase.Core;
using NotchBase.SDK;
using static NotchBase.Desktop.Program;

namespace NotchBase.Desktop;

internal static class IndicatorChecks
{
    public static void Run(string folder)
    {
        const string id = "org.example.quota";
        Directory.CreateDirectory(folder);
        using var app = new DesktopHost(new StateStore(folder), testing: true, milliseconds: () => 0);
        app.Options.ReduceMotion = true;
        app.Options.IslandOpacity = app.Options.PointerOpacity = 100;
        app.Start(false);
        var path = Path.GetFullPath($"build/windows/plugins/{id}-1.0.0.notchplugin");
        app.Extensions.Install(app.Workspace, app.Extensions.Preview(app.Workspace, path), 0);
        app.Options.IslandModules = [id];
        Require(app.Commit(), "select the module packaged from the extracted kit");
        Pump();
        var surface = app.Panel.Surface;
        Button Launcher() => OverlayChecks.FindButton(surface, "查看额度示例")!;
        bool Shows(string text) => SettingsChecks.Find<TextBlock>(surface).Any(t => t.IsVisible && t.Text == text);
        var card = app.Extensions.CreateView(id);
        void Click(string action, int count = 1)
        {
            var button = SettingsChecks.Find<Button>(card).Single(b => AutomationProperties.GetName(b) == action);
            for (int i = 0; i < count; ++i)
                button.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
            Pump();
        }
        var original = Launcher();
        bool MatchesWidth(FrameworkElement element, double expected) => element.Width == expected &&
            Math.Abs(element.ActualWidth - expected) * VisualTreeHelper.GetDpi(element).DpiScaleX <= 1;
        var first = surface.Width;
        Require(first < 151 && Shows("Kimi") && Shows("8%"), "natural quota indicator fits its content");
        Snapshot(surface, "quota-fit.png");
        int resizes = 0;
        void CountResize(object sender, SizeChangedEventArgs args)
        {
            if (args.WidthChanged) resizes++;
        }
        surface.SizeChanged += CountResize;
        Click("切换示例", 100);
        surface.SizeChanged -= CountResize;
        Require(Shows("100%") && Launcher() == original && resizes == 1 && surface.Width > first,
            "a burst of 100 status changes uses the final value and one visible resize");
        Click("切换示例", 2);
        Require(Shows("8%") && MatchesWidth(surface, first), "a second burst restores the short value");
        Click("切换宽度");
        Require(MatchesWidth(surface, 151) && Launcher() == original,
            "127 DIP preference plus padding, without a text change or a new button");
        Snapshot(surface, "quota-fixed.png");
        Click("切换示例");
        Require(Shows("100%") && MatchesWidth(surface, 151) && Launcher() == original,
            "fixed numeric updates preserve the button and the window");
        Snapshot(surface, "quota-full.png");
        var notice = app.PostNotice(Workspace.Timer, new(Left: new(Text: "计时结束")))!;
        Pump();
        Require(Shows("计时结束") && !Shows("Kimi"), "a notice replaces the status");
        Click("切换宽度");
        Click("切换示例");
        Require(Shows("计时结束") && !Shows("¥32.60") && notice.Cancel(), "covered changes leave the notice alone");
        Pump();
        Require(Shows("¥32.60") && Shows("示例账户") && Shows("\uE8C7") && surface.Width != 151,
            "restoring uses the latest icon, mixed text, value and remeasured width");
        Snapshot(surface, "quota-restored.png");
        Click("切换示例");
        Require(MatchesWidth(surface, first) && Shows("8%"), "returning to the first account restores its width");
        app.Options.IslandModules = [id, Workspace.Links];
        Require(app.Commit(), "pair quota status with a stable launcher");
        Pump();
        Require(MatchesWidth(Launcher(), first - 8), "two indicators have independent padding and natural widths");
        Snapshot(surface, "quota-pair.png");
        var paired = Launcher();
        var adjacent = OverlayChecks.FindButton(surface, "查看常用入口")!;
        Click("切换示例");
        double boundary = adjacent.TranslatePoint(new Point(), surface).X;
        Require(paired == Launcher() && paired.ActualWidth > first - 8 &&
                Math.Abs(boundary - paired.ActualWidth) <= 1 &&
                Math.Abs(boundary + adjacent.ActualWidth - surface.ActualWidth) <= 1,
            "the two click targets still meet at the new boundary");
        Launcher().RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
        Pump();
        Require(app.Panel.Session.Expanded && OverlayChecks.FindButton(surface, "切换示例") != null,
            "an updated status still opens its card");
        Console.WriteLine("PASS quota indicator, fixed and live updates, notice recovery and navigation");
    }

    public static void Scales(string _)
    {
        foreach (double scale in new[] { 1d, 1.25, 1.5, 1.75, 2 })
        {
            AtScale(scale);
            Console.WriteLine($"PASS indicator layout at {scale * 100}% WPF scale");
        }
    }

    // Detached WPF roots exercise font metrics and rounding without changing the desktop.
    private static void AtScale(double scale)
    {
        var dpi = new DpiScale(scale, scale);
        var status = new CompactIndicator("额度 ABC", "¥32.60", .68);
        var item = new IndicatorLine("测试", "\uE916", dpi, null, () => status);
        var canvas = new Grid { UseLayoutRounding = true, Children = { item.Body } };
        VisualTreeHelper.SetRootDpi(canvas, dpi);
        void Draw(double width, CompactAlignment alignment = CompactAlignment.Center)
        {
            status = status with { Width = CompactWidth.Fixed(width), Alignment = alignment };
            var bounds = new Size(412, 31);
            var result = IndicatorLine.Arrange(bounds, item, null, false);
            canvas.Measure(bounds);
            canvas.Arrange(new Rect(result.Size));
            canvas.UpdateLayout();
        }
        TextBlock[] Visible() => SettingsChecks.Find<TextBlock>(canvas)
            .Where(t => t.Visibility == Visibility.Visible && t.ActualWidth > 0).ToArray();
        double IconStart() => Visible().Single(t => t.Text == "\uE916").TranslatePoint(new Point(), canvas).X;
        Draw(220, CompactAlignment.Leading);
        var start = IconStart();
        Require(Visible().Length == 3 && start <= 1, $"leading alignment and mixed text at {scale}");
        Draw(220);
        var center = IconStart();
        Draw(220, CompactAlignment.Trailing);
        var end = IconStart();
        Require(end > center && center > start && Math.Abs(center - (start + end) / 2) * scale <= 1.5,
            $"center the complete group at {scale}");
        Draw(74);
        Require(Visible().Select(t => t.Text).Order().SequenceEqual(new[] { "\uE916", "¥32.60" }.Order()),
            $"a narrow slot retains the icon and the value at {scale}");
        Draw(16);
        Require(Visible().Single().Text == "\uE916", $"an icon fits at the minimum size at {scale}");
        status = new(Text: "中", Value: "8%");
        var full = new Size(412, 31);
        var shortLabel = IndicatorLine.Arrange(full, item, null, false);
        status = status with { Text = "更新完成" };
        var longLabel = IndicatorLine.Arrange(full, item, null, false, shortLabel);
        status = status with { Value = "100%" };
        var longNumber = IndicatorLine.Arrange(full, item, null, false, longLabel);
        Require(shortLabel.Size.Width < longLabel.Size.Width && longLabel.Size.Width < longNumber.Size.Width,
            $"measure the latest name and numeric value before a layout pass at {scale}");
        status = status with { Value = "888%" };
        var sameDigits = IndicatorLine.Arrange(full, item, null, false, longNumber);
        Require(sameDigits.Size.Width == longNumber.Size.Width, $"tabular digits keep a stable width at {scale}");
        foreach (var width in new[] { CompactWidth.Fixed(364), CompactWidth.ContentFit, CompactWidth.Fixed(364) })
        {
            status = status with { Width = width };
            var pair = IndicatorLine.Arrange(full, item, null, true);
            var swapped = IndicatorLine.Arrange(full, null, item, true);
            Require(pair.Right?.Width == 88 && swapped.Left?.Width == 88 && pair.Left == swapped.Right,
                "a changing module cannot collapse the adjacent built-in indicator");
        }
        Require(IndicatorLine.Label(16, "常用入口", "\uE734") is TextBlock { Text: "\uE734" },
            "a constrained launcher owns just its icon");
    }
}
