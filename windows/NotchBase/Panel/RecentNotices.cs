using System;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Threading;
using NotchBase.Core;
using static NotchBase.Desktop.PanelUi;

namespace NotchBase.Desktop;

internal sealed partial class IslandWindow
{
    private Button? bell;
    private Border? bellDot, compactDot;
    private StackPanel? savedCards;
    private double savedOffset;
    private bool recentQueued;

    private static Border UnreadDot(double size)
    {
        var dot = Block(Accent, size / 2);
        dot.Width = dot.Height = size;
        dot.VerticalAlignment = VerticalAlignment.Top;
        dot.HorizontalAlignment = HorizontalAlignment.Right;
        dot.IsHitTestVisible = false;
        return dot;
    }

    private Button NoticeBell()
    {
        bellDot = UnreadDot(6);
        var icon = new Grid { Width = 19, Height = 19, Children = { Glyph("\uEA8F", 14), bellDot } };
        bell = Tap(icon, "最近通知", ToggleRecent, 26, 26, Paint(0x191919));
        bell.Focusable = true;
        AutomationProperties.SetAutomationId(bell, "RecentNotices");
        UpdateBell();
        return bell;
    }

    private void UpdateBell()
    {
        int unread = Notices.UnreadCount;
        if (compactDot != null)
        {
            compactDot.Visibility = unread > 0 ? Visibility.Visible : Visibility.Collapsed;
            AutomationProperties.SetName(compactDot, $"最近通知，{unread} 条未读");
        }
        if (bell == null || bellDot == null) return;
        bellDot.Visibility = unread > 0 ? Visibility.Visible : Visibility.Collapsed;
        bell.Background = savedCards == null ? Paint(0x191919) : Active;
        string title = savedCards == null ? "最近通知" : "返回面板";
        bell.ToolTip = title;
        AutomationProperties.SetName(bell, unread == 0 ? title : $"{title}，{unread} 条未读");
    }

    private void RecentChanged()
    {
        if (recentQueued || disposed || bell == null && compactDot == null) return;
        recentQueued = true;
        Dispatcher.InvokeAsync(() =>
        {
            recentQueued = false;
            if (disposed) return;
            UpdateBell();
            if (savedCards != null && scroller != null) scroller.Content = RecentList();
        }, DispatcherPriority.Render);
    }

    // Reuse the current page and its controls when the user returns from the bell.
    private void ToggleRecent()
    {
        if (!Session.Expanded || scroller?.Content is not StackPanel content) return;
        if (savedCards == null)
        {
            savedCards = content;
            savedOffset = scroller.VerticalOffset;
            scroller.Content = RecentList();
            scroller.ScrollToTop();
            visibleCards.Clear();
            UpdateVisibleWork();
            host.Extensions.Present([]);
        }
        else
        {
            scroller.Content = savedCards;
            savedCards = null;
            scroller.ScrollToVerticalOffset(savedOffset);
            var viewport = scroller;
            Dispatcher.InvokeAsync(() => UpdateVisibleCards(viewport), DispatcherPriority.Loaded);
        }
        Session.ProtectResize(Native.Now);
        UpdateBell();
    }

    private StackPanel RecentList()
    {
        var list = new StackPanel { Margin = new Thickness(PageMeasurement.PageInset, 0, PageMeasurement.PageInset, 15) };
        Button Control(string id, string label, Action action, bool enabled)
        {
            var control = Tap(label, label, action, fill: Edge, height: 26);
            control.Focusable = true;
            control.IsEnabled = enabled;
            AutomationProperties.SetAutomationId(control, id);
            return control;
        }
        var back = Tool("\uE72B", "返回面板", ToggleRecent);
        back.Focusable = true;
        list.Children.Add(Line(Caption("最近通知", 14, Ink, true), back.Gap(0, 0, 8), Inline(
            Control("MarkAllNoticesRead", "全部已读", Notices.MarkAllRead, Notices.UnreadCount > 0),
            Control("ClearRecentNotices", "清空", Notices.ClearRecent, Notices.Recent.Count > 0).Gap(6))).Gap(0, 0, 0, 4));
        foreach (var result in Notices.Recent)
        {
            if (!Model.Active(result.Source)) continue;
            var source = Model.Info(result.Source);
            string time = result.PostedAt.ToString("HH:mm");
            string state = result.Unread ? "未读" : "已读";
            var title = Line(Caption(source.Title, 12, result.Unread ? Accent : Soft, true),
                Glyph(source.Icon, 12, result.Unread ? Accent : Soft).Gap(0, 0, 6), Caption(time, 11, Muted).Gap(8));
            var message = Caption(result.Message, 13, Ink);
            message.TextWrapping = TextWrapping.Wrap;
            var open = Tap(Stack(title, message.Gap(0, 4)), $"{state}，{source.Title}，{time}，{result.Message}",
                () =>
                {
                    if (savedCards != null && Model.Active(result.Source) && Notices.OpenRecent(result.Id))
                        Reveal(result.Source);
                }, height: double.NaN, fill: Brushes.Transparent, radius: 10);
            open.HorizontalContentAlignment = HorizontalAlignment.Stretch;
            open.Padding = new Thickness(12, 9, 12, 9);
            open.Focusable = true;
            open.ToolTip = null;
            AutomationProperties.SetAutomationId(open, "RecentNotice-" + result.Id);
            Button? mark = null;
            if (result.Unread)
            {
                mark = Tool("\uE73E", "标为已读", () => Notices.MarkRead(result.Id), selected: true).Gap(0, 0, 10);
                mark.Focusable = true;
                AutomationProperties.SetName(mark, $"标为已读，{source.Title}，{result.Message}");
                AutomationProperties.SetAutomationId(mark, "MarkNoticeRead-" + result.Id);
            }
            list.Children.Add(Block(PanelUi.Panel, 11, Line(open, right: mark)).Gap(0, 6));
        }
        if (list.Children.Count == 1)
        {
            var empty = Caption("暂无通知", 13, Soft);
            empty.HorizontalAlignment = HorizontalAlignment.Center;
            list.Children.Add(Block(PanelUi.Panel, 11, empty.Gap(0, 26, 0, 26)).Gap(0, 6));
        }
        return list;
    }
}
