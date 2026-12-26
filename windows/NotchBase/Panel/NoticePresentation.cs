using System;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Automation.Peers;
using System.Windows.Controls;
using System.Windows.Media;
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
    private Grid? titleSlot;
    private Guid? announcedNotice;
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
        Notices.SetPaused(!ownClick && ((held ?? Native.MouseButtons().Held) || Native.ForegroundIsInteracting()), "gesture");
        Notices.SetPaused(Native.FullScreen(Session.Expanded ? current : SelectedDisplay(), handle), "fullscreen");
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
    internal Guid? WakeTarget => VisibleNotice is { } item && item.Id == noticeLine?.Id &&
        noticeButton is { IsVisible: true } && (announcedNotice == item.Id || CanReadNotice && Surface.Opacity > 0)
            ? item.Id : null;

    internal void Wake(int hold, Guid? target)
    {
        if (target is { } id && VisibleNotice?.Id == id) OpenNotice(id, hold);
        else Open(null, hold);
    }

    private void OpenNotice(Guid id, int hold)
    {
        if (VisibleNotice is not { } current || current.Id != id ||
            !Model.Active(current.Source) || !Notices.Consume(id)) return;
        Reveal(current.Source, hold);
    }

    // Only the title slot changes on entry and exit. The page and card tree
    // keep their measurements, keyboard selection and scroll position.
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
            double boundary = dots.DesiredSize.Width > 0
                ? (width - dots.DesiredSize.Width) / 2 : width - buttons.DesiredSize.Width;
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
        if (titleSlot is not { } slot || !Session.Expanded) return;
        DetachNotice();
        if (slot.Children.Count > 1) slot.Children.RemoveAt(1);
        var item = VisibleNotice;
        slot.Children[0].Visibility = item == null ? Visibility.Visible : Visibility.Collapsed;
        if (item == null) return;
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
        compactWidth = Math.Min(CompactWidthLimit, Math.Ceiling(line.Layout.Size.Width) + 28);
        compactHeight = CompactHeightLimit;
        return NoticeButton(item, line, compactWidth, compactHeight);
    }

    private NoticeLine CreateNoticeLine(NoticeQueue.Item item, ModuleSurface surface, Size available)
    {
        var provider = host.LayoutProvider(item.Source);
        var line = new NoticeLine(item, provider, surface, available, new DpiScale(current.Scale, current.Scale),
            !Motion, Notices.Elapsed, reading);
        reading = line.State;
        if (delivered != line.Layout)
        {
            delivered = line.Layout;
            delivered.Deliver(provider);
        }
        return noticeLine = line;
    }

    private Button NoticeButton(NoticeQueue.Item item, NoticeLine line, double width, double height)
    {
        string name = $"查看{Model.Info(item.Source).Title}，{item.Notice.AccessibilityLabel}";
        var button = noticeButton = Tap(line.Body, name, () => OpenNotice(item.Id, 3500),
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
        if (announcedNotice == item.Id || noticeButton == null) return;
        announcedNotice = item.Id;
        if (AutomationPeer.ListenerExists(AutomationEvents.LiveRegionChanged))
            UIElementAutomationPeer.CreatePeerForElement(noticeButton)?.RaiseAutomationEvent(AutomationEvents.LiveRegionChanged);
    }
}
