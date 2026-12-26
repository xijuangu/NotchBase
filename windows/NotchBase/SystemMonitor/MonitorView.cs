using System;
using System.Collections.Generic;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Media;
using NotchBase.SDK;
using static NotchBase.SDK.ModuleCardUI;

namespace NotchBase.SystemMonitor;

public sealed partial class SystemMonitorModule
{
    public FrameworkElement CreateView(IModuleContext context)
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
        var track = Line(memoryBar, null, Gap(total, 9));
        var summary = Line(Inline(Gap(Glyph("\uE915", 8, Accent), 0, 0, 5), note), null, available);
        var bars = new List<Border>();
        var hot = Paint(0xFFB663);
        void Draw(Usage data)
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
            double[] rates = data.BarValues(options.ShowCores);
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
                    cores.Children.Add(Gap(container, 1, 0, 1));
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
                if (Motion) bar.BeginAnimation(FrameworkElement.HeightProperty, Ease(from, bar.Height, 200));
                string label = count == 1 ? "CPU" : after == start + 1 ? $"CPU {after}" : $"CPU {start + 1}–{after}";
                ((FrameworkElement)cores.Children[i]).ToolTip = $"{label} · {value * 100:0}%";
            }
        }

        static FrameworkElement Label(string title, TextBlock number)
        {
            var box = Line(Caption(title, 12, Soft, true), null, number);
            box.Width = 89;
            return Gap(box, 0, 0, 12);
        }
        var view = Stack(Line(cores, Label("CPU", cpu)), Gap(Line(track, Label("内存", memory)), 0, 5), Gap(summary, 0, 7));
        view.SizeChanged += (_, e) =>
        {
            if (!e.WidthChanged) return;
            bool wide = e.NewSize.Width >= 440;
            cpu.FontSize = memory.FontSize = wide ? 21 : 18;
            note.FontSize = available.FontSize = total.FontSize = wide ? 12 : 11;
        };
        Observe(view, true, Draw);
        return view;
    }
}
