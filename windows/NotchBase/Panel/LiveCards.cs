using System;
using System.Collections.Generic;
using System.Linq;
using System.Text;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Documents;
using System.Windows.Media;
using System.Windows.Threading;
using NotchBase.Core;
using NotchBase.SDK;
using static NotchBase.Desktop.PanelUi;

namespace NotchBase.Desktop;

internal sealed partial class IslandWindow
{
    private readonly Sampling sampler = new();
    private readonly DispatcherTimer samples = new(DispatcherPriority.Background);
    private readonly DispatcherTimer ticks = new(DispatcherPriority.Background);
    private readonly List<(string Id, Action<DateTimeOffset> Update)> timeLabels = [];
    private readonly Dictionary<string, IndicatorLine> indicators = [];
    private Action? reflowIndicators;
    private bool indicatorQueued;
    private List<string> visibleCards = [], measuredCards = [];
    private Action? updateTimer;
    private long displayedMinute = -1;
    internal bool SamplingActive => samples.IsEnabled;
    internal bool ClockActive => ticks.IsEnabled;
    private Action<Usage>? showUsage;
    private Usage? usage;
    private long lastSample;
    // CPU needs a second read even if the island is rearranged after the first.
    private int SampleInterval => usage?.Cpu == null ? 600 : Options.SampleSeconds * 1000;
    private bool detailed;

    private ModuleSize BuiltInSize(string id, ModuleSpace space) =>
        id == Workspace.Links && Options.Shortcuts.Count == 0 ? default : new(Width: space.Available.Width);

    private FrameworkElement BuildModule(string id, out Func<INotchModule?>? receiver)
    {
        receiver = null;
        return id switch
        {
            Workspace.Monitor => MonitorView(),
            Workspace.Timer => TimerView(),
            Workspace.Links => ShortcutsView(),
            _ => Model.Cards.TryGetValue(id, out var card) ? SharedView(card) : host.Extensions.CreateView(id, out receiver)
        };
    }

    private void InitUpdates()
    {
        samples.Tick += (_, _) => Sample();
        ticks.Tick += (_, _) => UpdateClocks();
    }

    private void StopUpdates()
    {
        ticks.Stop();
        samples.Stop();
    }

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
        updateTimer = null;
        timerCard = null;
        showUsage = null;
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
        if (showUsage == null || !CardVisible(Workspace.Monitor))
        {
            samples.Stop();
            sampler.Suspend();
            usage = null;
        }
        else if (!samples.IsEnabled)
        {
            if (usage == null || Native.Now - lastSample >= SampleInterval) Sample();
            else
            {
                showUsage(usage);
                samples.Interval = TimeSpan.FromMilliseconds(Math.Max(100, SampleInterval - (Native.Now - lastSample)));
                samples.Start();
            }
        }
        // A newly visible clock needs the current time even within the same minute.
        displayedMinute = -1;
        if (timeLabels.Count > 0 || updateTimer != null) UpdateClocks();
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
        // The host's separate deadline alarm keeps running when the digits are offscreen.
        if (updateTimer != null && CardVisible(Workspace.Timer))
        {
            updateTimer();
            var remaining = Clock.Milliseconds;
            if (remaining > 0) wait = Math.Min(wait, (remaining - 1) % 1000 + 1);
        }
        if (wait == long.MaxValue) { ticks.Stop(); return; }
        ticks.Interval = TimeSpan.FromMilliseconds(Math.Max(50, wait + 5));
        ticks.Start();
    }

    private void Sample()
    {
        if (disposed || showUsage == null) { samples.Stop(); return; }
        lastSample = Native.Now;
        usage = sampler.Read(detailed);
        showUsage(usage);
        samples.Interval = TimeSpan.FromMilliseconds(SampleInterval);
        samples.Start();
    }

    private double compactWidth = 150;
    private double compactHeight = 31;
    private double CompactHeightLimit => Math.Min(IndicatorLine.Height, current.Height);

    private FrameworkElement Compact()
    {
        compactHeight = CompactHeightLimit;
        var (first, second) = Model.IslandContent(Clock.Status != TimerStatus.Ready);
        bool paired = second != null;
        var left = NativeIndicator(first);
        var right = NativeIndicator(second);
        var bounds = new Size(CompactWidthLimit, compactHeight);
        var layout = IndicatorLine.Arrange(bounds, left, right, paired);
        var button = CompactButton(first, paired, layout.Left!.Value, left);
        var other = paired ? CompactButton(second, true, layout.Right!.Value, right) : null;
        var strip = new IndicatorStrip(compactHeight);
        strip.SetItems(button, other);
        compactDot = Block(Accent, 3);
        compactDot.Width = compactDot.Height = 5;
        compactDot.VerticalAlignment = VerticalAlignment.Top;
        compactDot.HorizontalAlignment = HorizontalAlignment.Right;
        compactDot.IsHitTestVisible = false;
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
                host.LayoutProvider(id), () => host.Extensions.Indicator(id));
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
        else if (id == Workspace.Timer)
        {
            var text = Caption(Clock.Status == TimerStatus.Finished ? "完成" : Countdown.Format(Clock.Seconds),
                paired ? 11 : 12, Accent, true);
            Typography.SetNumeralAlignment(text, FontNumeralAlignment.Tabular);
            if (Clock.Status == TimerStatus.Running)
                updateTimer = () => text.Text = Countdown.Format(Clock.Seconds);
            bool paused = Clock.Status == TimerStatus.Paused;
            var phase = Caption(paused ? "暂停" : Clock.Phase, 12, Soft, true);
            content.Children.Add(Line(phase, paired ? null : Glyph(paused ? "\uE769" : "\uE916", 13, Accent).Gap(0, 0, 5), text));
        }
        else if (id == Workspace.Monitor)
        {
            var cpu = Caption("…", paired ? 11 : 12, Ink, true);
            var mem = Caption("…", paired ? 11 : 12, Ink, true);
            Typography.SetNumeralAlignment(cpu, FontNumeralAlignment.Tabular);
            Typography.SetNumeralAlignment(mem, FontNumeralAlignment.Tabular);
            var divider = Block(Edge, .5);
            divider.Height = 12;
            divider.Width = paired ? 0 : 1;
            int gap = paired ? 2 : 5;
            var processor = Glyph("\uE950", 12, Accent).Gap(0, 0, gap);
            var memory = Glyph("\uE977", 12, Paint(0x47C9FC)).Gap(0, 0, gap);
            var normalMemory = memory.Foreground;
            var high = Paint(0xFFB663);
            content.Children.Add(Line(divider, Inline(processor, cpu), Inline(memory, mem)));
            detailed = false;
            showUsage = data =>
            {
                cpu.Text = data.Cpu is { } rate ? $"{rate * 100:0}%" : "—";
                mem.Text = $"{data.Memory * 100:0}%";
                processor.Foreground = data.Cpu > .85 ? high : Accent;
                memory.Foreground = data.Memory > .85 ? high : normalMemory;
                AutomationProperties.SetName(content, $"CPU {cpu.Text}，内存 {mem.Text}");
            };
        }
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
            var count = id == Workspace.Links && Options.Shortcuts.Count > 0
                ? Caption(Options.Shortcuts.Count.ToString(), 11, Soft).Gap(4) : null;
            content.Children.Add(IndicatorLine.Label(allocation.Width, info?.Title ?? "NotchBase",
                info?.Icon ?? "\uE8A9", count));
        }
        var button = Tap(content, info == null ? "展开 NotchBase" : "查看" + info.Title, () =>
        {
            if (id != null && Model.Active(id)) Reveal(id, hold: 0);
            else Open(null, 0);
        }, allocation.Width + 2 * inset, compactHeight, Brushes.Transparent);
        button.HorizontalContentAlignment = HorizontalAlignment.Stretch;
        return button;
    }

    private FrameworkElement MonitorView()
    {
        var cpu = Caption("—", 18, Ink, true);
        var memory = Caption("—", 18, Ink, true);
        var total = Caption("", 11, Soft, true);
        var cores = new UniformGrid { Rows = 1, Height = 25 };
        var memoryBar = Block(Edge, 4);
        memoryBar.Height = 8;
        memoryBar.VerticalAlignment = VerticalAlignment.Center;
        var fill = Block(new LinearGradientBrush(Color.FromRgb(0, 215, 193), Color.FromRgb(74, 200, 255), 0), 4);
        var transform = new ScaleTransform(0, 1);
        fill.RenderTransform = transform;
        memoryBar.Child = fill;
        var note = Caption("", 11, Soft);
        var available = Caption("", 11, Soft);
        var track = Line(memoryBar, null, total.Gap(9));
        var summary = Line(Inline(Glyph("\uE915", 8, Accent).Gap(0, 0, 5), note), null, available);
        detailed = Options.ShowCores;
        var bars = new List<Border>();
        var hot = Paint(0xFFB663);
        showUsage = data =>
        {
            cpu.Text = data.Cpu.HasValue ? $"{data.Cpu.Value * 100:0}%" : "—";
            memory.Text = $"{data.Memory * 100:0}%";
            const double gb = 1024d * 1024 * 1024;
            total.Text = $"{data.Total / gb:0.#} GB";
            note.Text = $"已用  {(data.Total - data.Available) / gb:0.0} GB";
            available.Text = $"可用  {data.Available / gb:0.0} GB";
            double previous = transform.ScaleX;
            transform.ScaleX = data.Memory;
            if (Motion) transform.BeginAnimation(ScaleTransform.ScaleXProperty, Ease(previous, data.Memory, 215));
            double[] rates = data.Cores.Length > 0 && detailed ? data.Cores : [data.Cpu ?? 0];
            int count = Math.Min(cores.ActualWidth >= 350 ? 64 : 32, rates.Length);
            if (bars.Count != count)
            {
                cores.Children.Clear();
                bars.Clear();
                for (int i = 0; i < count; ++i)
                {
                    var bar = Block(Accent, count == 1 ? 4 : 2);
                    bar.VerticalAlignment = VerticalAlignment.Bottom;
                    bar.Height = 0;
                    var container = Block(Edge, count == 1 ? 4 : 3, bar);
                    container.Height = count == 1 ? 8 : 25;
                    container.VerticalAlignment = VerticalAlignment.Center;
                    cores.Children.Add(container.Gap(1, 0, 1));
                    bars.Add(bar);
                }
            }
            for (int i = 0; i < count; ++i)
            {
                int start = i * rates.Length / count, after = (i + 1) * rates.Length / count;
                double value = 0;
                for (int j = start; j < after; ++j) value += rates[j];
                value /= after - start;
                var bar = bars[i];
                bar.Background = value > .85 ? hot : Accent;
                double from = bar.Height;
                bar.Height = Math.Max(1, value * (count == 1 ? 8 : 25));
                if (Motion) bar.BeginAnimation(HeightProperty, Ease(from, bar.Height, 200));
                string label = count == 1 ? "CPU" : after == start + 1 ? $"CPU {after}" : $"CPU {start + 1}–{after}";
                ((FrameworkElement)cores.Children[i]).ToolTip = $"{label} · {value * 100:0}%";
            }
        };

        static FrameworkElement Label(string title, TextBlock number)
        {
            var box = Line(Caption(title, 12, Soft, true), null, number);
            box.Width = 89;
            return box.Gap(0, 0, 12);
        }
        var view = Stack(Line(cores, Label("CPU", cpu)), Line(track, Label("内存", memory)).Gap(0, 5), summary.Gap(0, 7));
        view.SizeChanged += (_, e) =>
        {
            if (!e.WidthChanged) return;
            bool wide = e.NewSize.Width >= 440;
            cpu.FontSize = memory.FontSize = wide ? 21 : 18;
            note.FontSize = available.FontSize = total.FontSize = wide ? 12 : 11;
        };
        return view;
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
