using System;
using System.IO;
using System.Linq;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Threading;
using NotchBase.Core;
using NotchBase.SDK;
using static NotchBase.Desktop.Program;

namespace NotchBase.Desktop;

internal static class TransferChecks
{
    public static void Legacy(string folder) => Run(folder, "Tests/Compatibility/Transfer-260-Windows.notchplugin");

    public static void Run(string folder) => Run(folder, null);

    private static void Run(string folder, string? legacy)
    {
        const string id = "org.example.transfer";
        Directory.CreateDirectory(folder);
        long now = 0;
        using var app = new DesktopHost(new StateStore(folder), testing: true, milliseconds: () => now);
        app.Options.ReduceMotion = true;
        app.Start(false);
        app.Workspace.Resize(2);
        void Install(string name)
        {
            string version = name == id ? "1.1.0" : "1.0.0";
            var file = Path.GetFullPath(legacy != null && name == id
                ? legacy : $"build/windows/plugins/{name}-{version}.notchplugin");
            app.Extensions.Install(app.Workspace, app.Extensions.Preview(app.Workspace, file), 1);
        }
        Install(id);
        app.Workspace.Assign(Workspace.Links, 1);
        var panel = app.Panel;
        panel.Open(1);
        Pump();
        var surface = panel.Surface;
        Border Card(string name) => SettingsChecks.Find<Border>(surface)
            .Single(c => AutomationProperties.GetName(c) == name);
        var target = Card("传输助手");
        foreach (var (tier, width) in new[] { (PanelWidth.Standard, 356), (PanelWidth.Medium, 480), (PanelWidth.Wide, 560) })
        {
            if (app.Options.PanelWidth != tier)
            {
                app.Options.PanelWidth = tier;
                Require(app.Commit(), "save panel width");
            }
            Pump();
            var card = Card("传输助手");
            var text = SettingsChecks.Find<TextBlock>(card).Where(t => t.IsVisible).Select(t => t.Text).ToList();
            Require(Math.Abs(card.ActualWidth - width - 26) < 1.5 && card.ActualWidth == Card("常用入口").ActualWidth,
                    $"all visible cards share the {tier} content width");
            Require(text.Contains("2.4 MB/s") == (width >= 440) && text.Any(t => t.StartsWith("剩余")) == (width >= 530),
                    $"the {tier} view keeps the essential tasks and adds columns as space allows");
            Require(target == card, "size-only updates preserve the card and its controls");
            if (legacy == null) Snapshot(surface, $"transfer-{tier}.png");
        }
        panel.Navigate(-1);
        Pump();
        Require(Math.Abs(Card("CPU 与内存").ActualWidth - 626) < 1.5, "the built-in monitor uses the wide page budget");
        panel.Navigate(1);
        Pump();
        app.Options.IslandModules = [id, Workspace.Timer];
        panel.Collapse();
        Pump();
        var indicator = OverlayChecks.FindButton(surface, "查看传输助手")!;
        Require(Math.Abs(indicator.ActualWidth - 114) < 1 &&
                SettingsChecks.Find<TextBlock>(indicator).Any(t => t.Text.EndsWith("68%")),
                "the standard application adds only the eight DIP side insets to the indicator request");
        var widthBefore = surface.Width;
        app.Options.PanelWidth = PanelWidth.Standard;
        Require(app.Commit(), "save a different width tier while collapsed");
        Pump();
        Require(surface.Width == widthBefore, "card settings have no effect on the compact indicators");
        var demo = app.Extensions.CreateView(id);
        void Click(Button button)
        {
            button.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
            Pump();
        }
        void Step(string name) => Click(SettingsChecks.Find<Button>(demo).Single(b => AutomationProperties.GetName(b) == name));
        Step("模拟下载");
        Require(app.Notices.Current?.Notice.Right?.Value == "68%" &&
                OverlayChecks.FindButton(surface, "查看传输助手") == null, "the notice replaces both indicators");
        double noticeWidth = surface.Width;
        Step("推进至 90%");
        Require(surface.Width == noticeWidth && app.Notices.Current?.Notice.Right?.Value == "90%",
                "progress does not move the compact surface");
        Step("完成下载");
        now += 3000;
        app.Notices.Tick();
        Pump();
        Require(app.Notices.Current?.Notice.Left?.Text == "下载完成", "completion follows the live progress");
        now += 6000;
        app.Notices.Tick();
        Pump();
        Require(surface.Width == widthBefore && SettingsChecks.Find<TextBlock>(surface).Any(t => t.Text.EndsWith("100%")) &&
                Control<Border>(surface, "UnreadNoticeDot") is { IsVisible: true, IsHitTestVisible: false } &&
                app.Notices.Recent is [{ Unread: true, Message: "下载完成，182 MB" }],
                "the latest progress returns with the current indicator allocation");
        if (legacy == null)
        {
            // The old text-only indicator ended in 100% but displayed a truncated percentage.
            var value = SettingsChecks.Find<TextBlock>(surface).Single(t => t.Text == "100%" && t.IsVisible);
            Require(app.Extensions.Indicator(id) is { Value: "100%", Progress: 1 } &&
                value.ActualWidth + 1 >= value.DesiredSize.Width - value.Margin.Left - value.Margin.Right,
                "the installed example keeps the whole percentage visible beside its unread dot");
            Snapshot(surface, "transfer-unread.png");
        }
        if (legacy != null)
        {
            Console.WriteLine("PASS unmodified v2.6.0 module binary, layout callbacks, live progress and restoration");
            return;
        }
        panel.Open(0, 5000);
        Pump();
        Click(Control<Button>(surface, "RecentNotices")!);
        Click(Control<Button>(surface, "RecentNotice-" + app.Notices.Recent.Single().Id)!);
        Require(panel.Session.Page == 1 && app.Notices.UnreadCount == 0,
                "the installed result returns to its card and becomes read");

        void CardAction(string name) => Click(OverlayChecks.FindButton(Card("传输助手"), name) ??
            throw new InvalidOperationException("Missing transfer action " + name));
        var edit = panel.Dispatcher.InvokeAsync(() =>
        {
            var dialog = Application.Current.Windows.OfType<Window>().Single(w => w.IsVisible && w != panel);
            try
            {
                Require(dialog.Owner == null && dialog.ShowInTaskbar && dialog.Title.Contains("传输助手"),
                        "the imported card requests its own standalone settings window");
                var size = SettingsChecks.Find<CheckBox>(dialog).Single(c => c.Content is "完成提醒显示文件大小");
                Require(size.IsChecked == true, "the demo starts with the sample size visible");
                size.IsChecked = false;
                size.RaiseEvent(new RoutedEventArgs(CheckBox.ClickEvent));
            }
            finally { dialog.Close(); }
        }, DispatcherPriority.ApplicationIdle);
        CardAction("传输设置");
        edit.Task.GetAwaiter().GetResult();
        CardAction("模拟下载");
        CardAction("推进至 90%");
        Require(app.Notices.Current is { Source: id, Kind: NoticeKind.Progress, Notice.Right.Value: "90%" }
                && app.Notices.UnreadCount == 0, "updates remain temporary");
        CardAction("完成下载");
        panel.Collapse();
        Pump();
        now += 3000;
        app.Notices.Tick();
        Pump();
        Require(app.Notices.Current is { Source: id, Kind: NoticeKind.Result, Notice.AccessibilityLabel: "下载完成" }
                && app.Notices.UnreadCount == 1, "the next result respects the saved display choice");
        Click(Control<Button>(surface, "CompactNotice")!);
        Require(panel.Session is { Expanded: true, Page: 1 } && app.Notices.UnreadCount == 0,
                "a click on the live result also reopens the imported card");
        app.Options.PanelWidth = PanelWidth.Wide;
        Require(app.Commit(), "restore wide mode");
        Pump();
        Require(app.ChangeModule(id, false), "disable the transfer module");
        Pump();
        Require(surface.Width == 412, "inactive cards do not widen their former page");

        const string probe = "org.example.notice-probe";
        Install(probe);
        var announce = app.Extensions.ActionGroups().Single(g => g.Source == "构建进度").Choices.Single(a => a.Id == "announce");
        announce.Invoke();
        string[] labels = ["构建完成", "构建完成", "已生成，双端安装包", "下载，100%", "下载完成，182 MB",
            "🧑🏽‍💻 NotchBase 的 Windows 和 macOS 安装包已经构建完成，可以开始验收了。"];
        for (int i = 0; i < labels.Length; i++)
        {
            var item = app.Notices.Current ?? throw new InvalidOperationException($"Missing notice {i + 1}");
            Require(item.Source == probe && item.Notice.AccessibilityLabel == labels[i], "ordered notices from installed package");
            if (i == 0) Require(item.Notice.Left == null, "a single right segment");
            if (i == 1) Require(item.Notice.Right == null, "a single left segment");
            if (i == 3) Require(item.Notice.Right?.Progress == 1, "queued progress updates before presentation");
            Require(app.Notices.Consume(item.Id), "advance to the next notice");
        }
        Require(app.Notices.Current == null, "the six independent notices are drained");
        announce.Invoke();
        Require(app.Notices.Current != null && app.ChangeModule(probe, false) && app.Notices.Current == null,
                "deactivating an installed module cancels its pending notices");
        Require(app.ChangeModule(probe, true), "reactivate the author sample");
        announce.Invoke();
        Require(app.Notices.Current == null, "a previous activation cannot post new notices");
    }
}
