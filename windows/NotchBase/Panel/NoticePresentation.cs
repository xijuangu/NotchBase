using System;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Automation.Peers;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Threading;
using NotchBase.SDK;
using static NotchBase.Desktop.PanelUi;

namespace NotchBase.Desktop;

internal sealed partial class IslandWindow
{
    private readonly DispatcherTimer noticeAlarm = new(DispatcherPriority.Background);
    internal bool NoticeActive => noticeAlarm.IsEnabled;
    private NoticeQueue Notices => host.Notices;
    private NoticeQueue.Item? VisibleNotice => Notices.IsPaused ? null : Notices.Current;
    private bool CanReadNotice => Session.Expanded || CompactOpacity > 0;
    private bool ShowCompact => Options.Island || VisibleNotice != null;
    private bool noticeQueued;
    private NoticeLine? noticeLine;
    private NoticeLine.Playback? reading;
    private long? nextPageAt;
    private ModuleCompactLayout? delivered;
    private Button? noticeButton;
    private Border? resultSlot;
    private double HeaderExtent => HeaderHeight + (resultSlot?.Height ?? 0);
    private Grid? titleSlot;
    private Guid? announcedNotice, announcedSummary;
    private long readyAt;

    private void InitNotices()
    {
        Notices.Changed += NoticeChanged;
        Notices.RecentChanged += RecentChanged;
        noticeAlarm.Tick += (_, _) =>
        {
            noticeAlarm.Stop();
            SampleNoticePause();
            if (noticeButton is { IsLoaded: true } && VisibleNotice is { } item && noticeLine?.Id == item.Id &&
                (Notices.Remaining == null || nextPageAt <= Notices.Elapsed)) BeginReading(item);
            Notices.Tick();
            ScheduleNotice();
        };
    }

    private void SampleNoticePause(bool? held = null)
    {
        if (testing || Notices.Current == null) return;
        bool ownClick = IsMouseCaptureWithin || strip?.IsMouseCaptured == true;
        Notices.SetPaused(!ownClick && ((held ?? Native.MouseButtons().Held) || Native.ForegroundIsInteracting()), NoticePause.Gesture);
        Notices.SetPaused(Native.FullScreen(Session.Expanded ? current : SelectedDisplay(), handle), NoticePause.FullScreen);
    }

    private void StopNotices()
    {
        Notices.Changed -= NoticeChanged;
        Notices.RecentChanged -= RecentChanged;
        DetachNotice();
        reading = null;
    }

    private void DetachNotice()
    {
        noticeAlarm.Stop();
        if (!disposed && noticeLine != null && noticeLine.Id == Notices.Current?.Id) Notices.AwaitReadability();
        noticeLine?.Stop();
        noticeButton = null;
        noticeLine = null;
        nextPageAt = null;
    }

    private void ScheduleNotice()
    {
        noticeAlarm.Stop();
        if (!CanReadNotice || VisibleNotice == null || VisibleNotice.Id != noticeLine?.Id ||
            noticeButton is not { IsLoaded: true }) return;
        long time = Notices.Remaining ?? readyAt - Native.Now;
        if (nextPageAt.HasValue) time = Math.Min(time, nextPageAt.Value - Notices.Elapsed);
        noticeAlarm.Interval = TimeSpan.FromMilliseconds(Math.Max(1, time));
        noticeAlarm.Start();
    }

    // Keep the same pointer target at 0% opacity. Removing the line here would
    // change its hit area and make a stationary pointer toggle it repeatedly.
    private void NoticeOpacityChanged()
    {
        if (VisibleNotice is not { } item || noticeLine?.Id != item.Id || noticeButton is not { IsLoaded: true }) return;
        if (!CanReadNotice)
        {
            noticeAlarm.Stop();
            noticeLine.Stop();
            Notices.AwaitReadability();
        }
        else if (Notices.Remaining == null)
        {
            if (Native.Now >= readyAt) BeginReading(item);
            ScheduleNotice();
        }
    }

    private void NoticeChanged()
    {
        // A module can publish while the host is laying out a card. Finish
        // that operation first and draw only the last value of a burst.
        if (noticeQueued || disposed) return;
        noticeQueued = true;
        Dispatcher.InvokeAsync(() =>
        {
            noticeQueued = false;
            if (disposed) return;
            // Live progress is paint-only. It must not restart the deadline,
            // rearm a dwell or consume a mouse sample between pointer ticks.
            if (VisibleNotice is { } active && active.Id == noticeLine?.Id && noticeLine.Update(active.Notice))
            {
                if (noticeButton != null) AutomationProperties.SetName(noticeButton, NoticeLabel(active));
                Notices.Tick();
                return;
            }
            SampleNoticePause();
            var item = VisibleNotice;
            if (Notices.Current == null)
            {
                delivered = null;
                reading = null;
            }
            if (item != null || noticeLine != null)
            {
                if (Session.Expanded) UpdateNoticeTitle();
                else Refresh();
            }
            IdleRate();
            ScheduleNotice();
        }, DispatcherPriority.Render);
    }

    // WPF keeps IsVisible true at 0% opacity. A shortcut may follow an
    // already displayed message, but must leave a never-shown one unread.
    private bool Announced(NoticeQueue.Item item) => (item.IsSummary ? announcedSummary : announcedNotice) == item.Id;
    private NoticeQueue.Item? DisplayedNotice => VisibleNotice is { } item && item.Id == noticeLine?.Id &&
        noticeButton is { IsVisible: true } ? item : null;
    internal Guid? WakeTarget => DisplayedNotice is { } item && (Announced(item) || CanReadNotice && Surface.Opacity > 0)
        ? item.Id : null;

    internal void Wake(int hold, Guid? target)
    {
        if (target is { } id && VisibleNotice?.Id == id) OpenNotice(id, hold);
        else Open(null, hold);
    }

    private void OpenNotice(Guid id, int hold)
    {
        if (VisibleNotice is not { } current || current.Id != id) return;
        if (current.IsSummary)
        {
            if (!Notices.Consume(id)) return;
            if (!Session.Expanded) Open(null, hold);
            if (savedCards == null) ToggleRecent();
            else scroller?.ScrollToTop();
            return;
        }
        if (!Model.Active(current.Source) || !Notices.Consume(id)) return;
        Reveal(current.Source, hold);
    }

    // Only the header changes. Keep the existing viewport, input focus and card tree.
    private void SetTitleSlot(Grid header, FrameworkElement title, FrameworkElement dots, FrameworkElement buttons)
    {
        var slot = titleSlot = new Grid
        {
            Height = 30, ClipToBounds = true, HorizontalAlignment = HorizontalAlignment.Left
        };
        slot.Children.Add(title);
        header.Children.Insert(0, slot);
        void Fit(double width)
        {
            if (titleSlot != slot || disposed) return;
            double boundary = width - buttons.DesiredSize.Width;
            if (dots.DesiredSize.Width > 0)
            {
                double centerStart = (width - dots.DesiredSize.Width) / 2;
                boundary = Math.Min(centerStart, boundary - dots.DesiredSize.Width - 4);
                dots.RenderTransform = new TranslateTransform(boundary - centerStart, 0);
            }
            var limit = Math.Max(1, Math.Floor(boundary - 8));
            if (limit == slot.Width) return;
            slot.Width = limit;
            UpdateNoticeTitle();
        }
        dots.Measure(new Size(double.PositiveInfinity, HeaderHeight));
        buttons.Measure(new Size(double.PositiveInfinity, HeaderHeight));
        Fit(Wide - header.Margin.Left - header.Margin.Right);
        header.SizeChanged += (_, args) => Fit(args.NewSize.Width);
    }

    private void UpdateNoticeTitle()
    {
        if (titleSlot is not { } slot || resultSlot is not { } banner || !Session.Expanded) return;
        DetachNotice();
        if (slot.Children.Count > 1) slot.Children.RemoveAt(1);
        var item = VisibleNotice;
        bool result = item?.Kind == NoticeKind.Result;
        slot.Children[0].Visibility = item == null || result ? Visibility.Visible : Visibility.Collapsed;
        banner.Child = null;
        banner.Height = result ? 42 : 0;
        if (scroller != null)
        {
            scroller.MaxHeight = MaxHeightDip - HeaderExtent;
            if (scroller.IsLoaded) FitExpandedHeight(scroller.ActualHeight);
        }
        if (item == null) return;
        if (result)
        {
            double width = Math.Max(1, Wide - 30);
            var content = CreateNoticeLine(item, ModuleSurface.Title, new Size(Math.Max(1, width - 24), 21));
            var action = NoticeButton(item, content, width, 34);
            action.Background = Faint;
            action.VerticalAlignment = VerticalAlignment.Top;
            action.HorizontalContentAlignment = HorizontalAlignment.Left;
            action.Padding = new Thickness(12, 0, 12, 0);
            banner.Child = action;
            return;
        }
        var line = CreateNoticeLine(item, ModuleSurface.Title, new Size(slot.Width, 21));
        var button = NoticeButton(item, line, line.Layout.Size.Width, slot.Height);
        button.HorizontalAlignment = HorizontalAlignment.Left;
        slot.Children.Add(button);
    }

    private FrameworkElement CompactView()
    {
        if (VisibleNotice is not { } item) return Compact();
        var space = new Size(Math.Max(1, CompactWidthLimit - 28), Math.Max(1, CompactHeightLimit - 10));
        var line = CreateNoticeLine(item, ModuleSurface.Notice, space);
        compactWidth = Math.Min(CompactWidthLimit, Math.Max(item.Kind == NoticeKind.Result ? 132 : 0,
            Math.Ceiling(line.Body.Width) + 28));
        compactHeight = item.Kind == NoticeKind.Result ? Math.Min(current.Height, 48) : CompactHeightLimit;
        return NoticeButton(item, line, compactWidth, compactHeight);
    }

    private NoticeLine CreateNoticeLine(NoticeQueue.Item item, ModuleSurface surface, Size available)
    {
        var provider = item.IsSummary ? null : host.LayoutProvider(item.Source);
        var line = new NoticeLine(item, provider, NoticeSource(item), surface, available,
            new DpiScale(current.Scale, current.Scale),
            !Motion, Notices.Elapsed, reading);
        if (!item.IsSummary) reading = line.State;
        if (!item.IsSummary && delivered != line.Layout)
        {
            delivered = line.Layout;
            delivered.Deliver(provider);
        }
        return noticeLine = line;
    }

    private string NoticeSource(NoticeQueue.Item item) => item.IsSummary ? "离开期间" : Model.Info(item.Source).Title;

    private string NoticeLabel(NoticeQueue.Item item) =>
        $"查看{(item.IsSummary ? "最近通知，" : "")}{NoticeSource(item)}，{item.Notice.AccessibilityLabel}";

    private Button NoticeButton(NoticeQueue.Item item, NoticeLine line, double width, double height)
    {
        var button = noticeButton = Tap(line.Body, NoticeLabel(item), () => OpenNotice(item.Id, 3500),
            width, height, Brushes.Transparent);
        button.Focusable = true;
        button.ToolTip = null;
        AutomationProperties.SetAutomationId(button, "CompactNotice");
        AutomationProperties.SetLiveSetting(button, AutomationLiveSetting.Polite);
        button.Loaded += (_, _) =>
        {
            if (button != noticeButton || VisibleNotice?.Id != item.Id || disposed) return;
            bool entering = Motion && (closing != null || Surface.HasAnimatedProperties);
            readyAt = Native.Now + (entering ? 280 : 0);
            if (!entering || Notices.Remaining.HasValue) BeginReading(item);
            ScheduleNotice();
        };
        return button;
    }

    private void BeginReading(NoticeQueue.Item item)
    {
        if (!CanReadNotice || noticeLine?.Id != item.Id) return;
        Notices.Readable(item.Id, noticeLine.Duration);
        nextPageAt = noticeLine.Show(Notices.Elapsed);
        if (Announced(item) || noticeButton == null) return;
        if (item.IsSummary) announcedSummary = item.Id;
        else announcedNotice = item.Id;
        if (Motion && item.Kind == NoticeKind.Result)
        {
            var end = ((SolidColorBrush)noticeButton.Background).Color;
            var glow = new SolidColorBrush(end);
            noticeButton.Background = glow;
            glow.BeginAnimation(SolidColorBrush.ColorProperty,
                new ColorAnimation(((SolidColorBrush)Active).Color, end, TimeSpan.FromMilliseconds(720))
                    { FillBehavior = FillBehavior.Stop });
        }
        if (AutomationPeer.ListenerExists(AutomationEvents.LiveRegionChanged))
            UIElementAutomationPeer.CreatePeerForElement(noticeButton)?.RaiseAutomationEvent(AutomationEvents.LiveRegionChanged);
    }
}
