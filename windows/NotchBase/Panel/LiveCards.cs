using System;
using System.Collections.Generic;
using System.Linq;
using System.Text;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Threading;
using NotchBase.Core;
using NotchBase.SDK;
using static NotchBase.Desktop.PanelUi;

namespace NotchBase.Desktop;

internal sealed partial class IslandWindow
{
    private readonly DispatcherTimer ticks = new(DispatcherPriority.Background);
    private readonly List<(string Id, Action<DateTimeOffset> Update)> timeLabels = [];
    private readonly Dictionary<string, IndicatorLine> indicators = [];
    private Action? reflowIndicators;
    private bool indicatorQueued;
    private List<string> visibleCards = [], measuredCards = [];
    private long displayedMinute = -1;
    internal bool ClockActive => ticks.IsEnabled;

    private FrameworkElement BuildModule(string id, out Func<INotchModule?>? receiver)
    {
        receiver = null;
        return Model.Cards.TryGetValue(id, out var card) ? SharedView(card) : host.Extensions.CreateView(id, out receiver);
    }

    private void InitUpdates() => ticks.Tick += (_, _) => UpdateClocks();

    private void StopUpdates() => ticks.Stop();

    private void BeginRender()
    {
        StopUpdates();
        sizedCards.Clear();
        timeLabels.Clear();
        indicators.Clear();
        reflowIndicators = null;
        visibleCards.Clear();
        bell = null;
        bellDot = null;
        resultSlot = null;
        compactDot = null;
        savedCards = null;
    }

    private void EndRender()
    {
        // Expanded cards wait for the first measured viewport.
        if (Session.Expanded && scroller != null) return;
        UpdateVisibleWork();
        host.Extensions.Present(indicators.Keys, IndicatorChanged);
    }

    private bool CardVisible(string id) => !Session.Expanded || visibleCards.Contains(id);

    private void UpdateVisibleWork()
    {
        // A newly visible clock needs the current time even within the same minute.
        displayedMinute = -1;
        if (timeLabels.Count > 0) UpdateClocks();
    }

    private void IndicatorChanged(string id, CompactIndicator? _)
    {
        if (indicatorQueued || closing != null || !indicators.TryGetValue(id, out var line) || line.Measuring) return;
        indicatorQueued = true;
        Dispatcher.InvokeAsync(() =>
        {
            indicatorQueued = false;
            if (disposed || host.Busy || closing != null || Session.Expanded || VisibleNotice != null) return;
            reflowIndicators?.Invoke();
        }, DispatcherPriority.Render);
    }

    // Measurement and settings previews can construct a card without showing
    // it. Report only the current scroll viewport, including partial rows.
    private void UpdateVisibleCards(object sender, RoutedEventArgs args)
    {
        if (sender is ScrollViewer viewport && args.OriginalSource == viewport) UpdateVisibleCards(viewport);
    }

    private void UpdateVisibleCards(ScrollViewer currentViewport)
    {
        if (disposed || host.Busy || !Session.Expanded || currentViewport != scroller || savedCards != null ||
            scroller is not { ViewportHeight: > 0, Content: StackPanel stack } viewport) return;
        double start = viewport.VerticalOffset, end = start + viewport.ViewportHeight;
        measuredCards.Clear();
        foreach (FrameworkElement card in stack.Children)
        {
            if (card.Tag is not string id || card.ActualHeight <= 0) continue;
            double top = card.TranslatePoint(new Point(), stack).Y;
            if (top < end && top + card.ActualHeight > start) measuredCards.Add(id);
        }
        if (visibleCards.Count > 0 && visibleCards.SequenceEqual(measuredCards)) return;
        (visibleCards, measuredCards) = (measuredCards, visibleCards);
        UpdateVisibleWork();
        host.Extensions.Present(visibleCards);
    }

    private void UpdateClocks()
    {
        if (disposed) { ticks.Stop(); return; }
        long wait = long.MaxValue;
        if (timeLabels.Count > 0)
        {
            var local = DateTimeOffset.Now;
            long minute = local.Ticks / TimeSpan.TicksPerMinute;
            foreach (var (id, update) in timeLabels)
            {
                if (!CardVisible(id)) continue;
                if (minute != displayedMinute) update(local);
                wait = (60 - local.Second) * 1000 - local.Millisecond;
            }
            displayedMinute = minute;
        }
        if (wait == long.MaxValue) { ticks.Stop(); return; }
        ticks.Interval = TimeSpan.FromMilliseconds(Math.Max(50, wait + 5));
        ticks.Start();
    }

    private double compactWidth = 150;
    private double compactHeight = 31;
    private double CompactHeightLimit => Math.Min(IndicatorLine.Height, current.Height);

    private FrameworkElement Compact()
    {
        compactHeight = CompactHeightLimit;
        var (first, second) = Model.IslandContent(host.Extensions.CompactPriorityOf);
        bool paired = second != null;
        var left = NativeIndicator(first);
        var right = NativeIndicator(second);
        var bounds = new Size(CompactWidthLimit, compactHeight);
        var layout = IndicatorLine.Arrange(bounds, left, right, paired);
        var button = CompactButton(first, paired, layout.Left!.Value, left);
        var other = paired ? CompactButton(second, true, layout.Right!.Value, right) : null;
        var strip = new IndicatorStrip(compactHeight);
        strip.SetItems(button, other);
        compactDot = UnreadDot(5);
        AutomationProperties.SetAutomationId(compactDot, "UnreadNoticeDot");
        strip.Children.Add(compactDot.Gap(0, 3, 4));
        UpdateBell();
        strip.Resize(layout, bounds.Width);
        compactWidth = strip.Width;
        if (indicators.Count > 0) reflowIndicators = Reflow;
        return strip;

        IndicatorLine? NativeIndicator(string? id)
        {
            if (id == null || !host.Extensions.Contains(id)) return null;
            var info = Model.Info(id);
            return indicators[id] = new IndicatorLine(info.Title, info.Icon, new DpiScale(current.Scale, current.Scale),
                host.LayoutProvider(id), () => host.Extensions.Indicator(id), host.Extensions.CompactView(id, paired));
        }

        void Reflow()
        {
            var next = IndicatorLine.Arrange(bounds, left, right, paired, layout);
            if (next == layout) return;
            layout = next;
            var previous = compactWidth;
            strip.Resize(next, bounds.Width);
            compactWidth = strip.Width;
            if (previous == compactWidth) return;
            var from = Surface.ActualWidth;
            Surface.Width = compactWidth;
            Surface.BeginAnimation(WidthProperty, Motion && from > 0 ? Ease(from, compactWidth, 160) : null);
            // Observe owns mouse-button history, including short clicks between its samples.
            if (Native.Cursor(out var point))
                pointerSample = pointerSample with { OnIsland = current.Near(point, compactWidth, compactHeight) };
            UpdateCompactOpacity(animate: false);
        }
    }

    private Button CompactButton(string? id, bool paired, Size allocation, IndicatorLine? native)
    {
        var info = id == null ? null : Model.Info(id);
        double inset = IndicatorLine.Inset(paired);
        var content = new Grid
        {
            Height = Math.Max(0, compactHeight - 10), Margin = new Thickness(inset, 0, inset, 0), ClipToBounds = true
        };
        if (native != null) content.Children.Add(native.Body);
        else if (allocation.Width < 40) content.Children.Add(Glyph(info?.Icon ?? "\uE8A9", 13, Accent));
        else if (id != null && Model.Cards.TryGetValue(id, out var card) &&
                 card.Items.FirstOrDefault(item => item.Kind == "clock") is { } item)
        {
            var zone = CardFile.Zone(item.Value)!;
            var time = Caption("", 12, Accent, true);
            timeLabels.Add((id, local => time.Text = WorldClock.At(local, zone).Time));
            content.Children.Add(Line(Caption(item.Title, 12, Ink, true),
                Glyph("\uE909", 12, Soft).Gap(0, 0, 5), time));
        }
        else
        {
            content.Children.Add(IndicatorLine.Label(allocation.Width, info?.Title ?? "NotchBase",
                info?.Icon ?? "\uE8A9"));
        }
        var button = Tap(content, info == null ? "展开 NotchBase" : "查看" + info.Title, () =>
        {
            if (id != null && Model.Active(id)) Reveal(id, hold: 0);
            else Open(null, 0);
        }, allocation.Width + 2 * inset, compactHeight, Brushes.Transparent);
        button.HorizontalContentAlignment = HorizontalAlignment.Stretch;
        return button;
    }

    internal static string PreviewLine(string text)
    {
        // The card has room for a single line. Shared cards copy the original.
        var line = new StringBuilder(100);
        bool space = false;
        foreach (var rune in text.EnumerateRunes())
        {
            if (Rune.IsWhiteSpace(rune)) { space = line.Length > 0; continue; }
            if (line.Length >= 96) { line.Append('…'); break; }
            if (space) { line.Append(' '); space = false; }
            if (rune.IsBmp) line.Append((char)rune.Value);
            else line.Append(rune.ToString());
        }
        return line.ToString();
    }

    private FrameworkElement SharedView(SharedCard card)
    {
        var list = Stack();
        foreach (var item in card.Items)
        {
            FrameworkElement row;
            if (item.Kind == "clock")
            {
                var clock = Caption("", 16, Accent, true);
                var day = Caption("", 11, Soft);
                var zone = CardFile.Zone(item.Value)!;
                timeLabels.Add((card.ModuleId, local => (day.Text, clock.Text) = WorldClock.At(local, zone)));
                row = Line(Caption(item.Title, 13, Ink, true), Glyph("\uE909", 14, Soft).Gap(0, 0, 9),
                    Inline(day.Gap(8, 0, 10), clock));
                row.Height = 30;
                row.ToolTip = item.Value;
                row.Margin = new Thickness(8, 0, 10, 0);
            }
            else
            {
                var link = item.Kind == "link";
                var detail = link ? new Uri(item.Value).Host : PreviewLine(item.Value);
                var labels = Stack(Caption(item.Title, 13, Ink, true), Caption(detail, 11, Soft));
                var body = Line(labels, null, Glyph(link ? "\uE8A7" : "\uE8C8", 14, Accent).Gap(8));
                var button = Tap(body, (link ? "打开 " : "复制 ") + item.Title, () => host.Guard(() =>
                {
                    if (link) { DesktopHost.OpenLink(item.Value); Feedback("已打开"); }
                    else host.Copy(item.Value);
                }), height: 44, fill: Row, radius: 9);
                button.HorizontalContentAlignment = HorizontalAlignment.Stretch;
                button.ToolTip = item.Value;
                row = button;
            }
            if (list.Children.Count != 0) row.Margin = new Thickness(row.Margin.Left, 4, row.Margin.Right, 0);
            list.Children.Add(row);
        }
        return list;
    }
}
