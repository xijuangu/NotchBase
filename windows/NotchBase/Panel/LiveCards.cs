using System;
using System.Collections.Generic;
using System.Linq;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Media;
using System.Windows.Threading;
using NotchBase.Core;
using static NotchBase.Desktop.PanelUi;

namespace NotchBase.Desktop;

internal sealed partial class IslandWindow
{
    private readonly Sampling sampler = new();
    private readonly DispatcherTimer samples = new(DispatcherPriority.Background);
    private readonly DispatcherTimer seconds = new(DispatcherPriority.Background);
    private readonly DispatcherTimer undo = new(DispatcherPriority.Background);
    private readonly List<Action> timeLabels = [];
    private Action<Usage>? showUsage;
    private Usage? usage;
    private long lastSample;
    private bool detailed;

    private FrameworkElement BuildModule(string id) => id switch
    {
        Workspace.Monitor => MonitorView(),
        Workspace.Files => ShelfView(Workspace.Files, Shelf.Paths),
        Workspace.Text => ShelfView(Workspace.Text, Shelf.Texts),
        Workspace.Timer => TimerView(),
        Workspace.Links => ShelfView(Workspace.Links, Options.Shortcuts),
        _ => Model.Cards.TryGetValue(id, out var card) ? SharedView(card) : host.Extensions.CreateView(id)
    };

    private void InitUpdates()
    {
        samples.Tick += (_, _) => Sample();
        seconds.Tick += (_, _) => UpdateClocks();
        undo.Tick += (_, _) =>
        {
            undo.Stop();
            if (!Shelf.CanUndo && Session.Expanded) { Shelf.ForgetUndo(); Refresh(); }
        };
    }

    private void StopUpdates()
    {
        seconds.Stop();
        samples.Stop();
        undo.Stop();
    }

    private void BeginRender()
    {
        StopUpdates();
        timeLabels.Clear();
        showUsage = null;
    }

    private void EndRender()
    {
        if (showUsage == null)
        {
            sampler.Suspend();
            usage = null;
        }
        else if (usage == null || Native.Now - lastSample >= Options.SampleSeconds * 1000) Sample();
        else
        {
            showUsage(usage);
            samples.Interval = TimeSpan.FromMilliseconds(Math.Max(100, Options.SampleSeconds * 1000 - (Native.Now - lastSample)));
            samples.Start();
        }
        if (timeLabels.Count > 0) UpdateClocks();
    }

    private void UpdateClocks()
    {
        if (disposed || timeLabels.Count == 0) { seconds.Stop(); return; }
        foreach (var tick in timeLabels) tick();
        long ms = 1000 - DateTime.Now.Millisecond;
        if (Clock.Status == TimerStatus.Running && Clock.Milliseconds > 0)
            ms = Math.Min(ms, (Clock.Milliseconds - 1) % 1000 + 1);
        seconds.Interval = TimeSpan.FromMilliseconds(Math.Max(50, ms + 5));
        seconds.Start();
    }

    private void Sample()
    {
        if (disposed || showUsage == null) { samples.Stop(); return; }
        lastSample = Native.Now;
        usage = sampler.Read(detailed);
        showUsage(usage);
        samples.Interval = TimeSpan.FromMilliseconds(usage.Cpu == null ? 600 : Options.SampleSeconds * 1000);
        samples.Start();
    }

    private FrameworkElement Compact()
    {
        var content = new Grid { Height = 31, Margin = new Thickness(12, 0, 12, 0) };
        if (Clock.Busy || Clock.Status == TimerStatus.Finished)
        {
            var text = Caption(Clock.Status == TimerStatus.Finished ? "完成" : Countdown.Format(Clock.Seconds), 12, Accent, true);
            if (Clock.Status == TimerStatus.Running)
                timeLabels.Add(() => text.Text = Countdown.Format(Clock.Seconds));
            content.Children.Add(Line(Caption(Clock.Phase, 12, Soft, true), Glyph("\uE916", 13, Accent).Gap(0, 0, 5), text));
        }
        else if (Model.Active(Workspace.Monitor))
        {
            var cpu = Caption("…", 11, Ink, true);
            var mem = Caption("…", 11, Ink, true);
            content.Children.Add(Line(Inline(Glyph("\uE950", 13, Accent).Gap(0, 0, 5), cpu), null,
                Inline(Glyph("\uE977", 13, Paint(0x47C9FC)).Gap(0, 0, 5), mem)));
            detailed = false;
            showUsage = data =>
            {
                cpu.Text = data.Cpu is { } rate ? $"{rate * 100:0}%" : "—";
                mem.Text = $"{data.Memory * 100:0}%";
            };
        }
        else content.Children.Add(Inline(Glyph("\uE8A9", 14, Accent).Gap(5, 0, 7), Caption("NotchBase", 12, Ink, true)));
        var button = Tap(content, "展开 NotchBase", () => Open(null), Math.Min(150, Wide), 31, Brushes.Transparent);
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
            int count = Math.Min(32, rates.Length);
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
        return Stack(Line(cores, Label("CPU", cpu)), Line(track, Label("内存", memory)).Gap(0, 5), summary.Gap(0, 7));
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
                var zone = CardFile.Zone(item.Value)!;
                void Update() => clock.Text = TimeZoneInfo.ConvertTime(DateTimeOffset.UtcNow, zone).ToString("HH:mm:ss");
                Update();
                timeLabels.Add(Update);
                row = Line(Caption(item.Title, 13, Ink, true), Glyph("\uE909", 14, Soft).Gap(0, 0, 9), clock);
                row.Height = 30;
                row.ToolTip = item.Value;
                row.Margin = new Thickness(8, 0, 10, 0);
            }
            else
            {
                var body = Line(Caption(item.Title, 13, Ink, true), null, Glyph(item.Kind == "link" ? "\uE8A7" : "\uE8C8", 14, Accent));
                var button = Tap(body, item.Title, () => host.Guard(() =>
                {
                    if (item.Kind == "copy") host.Copy(item.Value);
                    else DesktopHost.OpenLink(item.Value);
                }), height: 35, fill: Row, radius: 9);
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
