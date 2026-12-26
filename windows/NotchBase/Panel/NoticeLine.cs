using System;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Documents;
using System.Windows.Media;
using System.Windows.Media.Animation;
using NotchBase.Core;
using NotchBase.SDK;
using static NotchBase.Desktop.PanelUi;

namespace NotchBase.Desktop;

/// Shared notice content for the compact window, expanded panel and author preview.
/// Keep the live value and progress visuals independent of the text viewport.
internal sealed class NoticeLine
{
    private readonly Segment? left, right;
    private readonly StackPanel row = Inline();
    internal Grid Body { get; } = new() { ClipToBounds = true };
    internal ModuleCompactLayout Layout { get; }
    internal Guid Id { get; }
    internal sealed record Playback(Guid Id, NoticeReading? Left, NoticeReading? Right, long RightAt, long RightOrigin);
    internal Playback State { get; }
    internal long Duration { get; }

    internal NoticeLine(NoticeQueue.Item item, IModuleLayoutProvider? provider,
        string source, ModuleSurface surface, Size available, DpiScale dpi, bool reduceMotion,
        long elapsed = 0, Playback? previous = null)
    {
        Id = item.Id;
        if (previous?.Id != Id) previous = null;
        bool title = surface == ModuleSurface.Title;
        TextBlock? heading = null;
        if (item.Kind == NoticeKind.Result)
        {
            heading = Caption(source, 11, Accent, true);
            heading.MaxWidth = title ? available.Width / 3 : available.Width;
            heading.Height = 16;
            heading.HorizontalAlignment = HorizontalAlignment.Center;
            VisualTreeHelper.SetRootDpi(heading, dpi);
            heading.Measure(available);
            heading.Width = Math.Min(heading.MaxWidth, Math.Ceiling(heading.DesiredSize.Width) + 1);
            if (title) available.Width = Math.Max(1, available.Width - heading.Width - 10);
        }
        if (item.Notice.Left is { } a) left = new(a, title, dpi);
        if (item.Notice.Right is { } b) right = new(b, title, dpi);
        Layout = ModuleCompactLayout.Resolve(provider, surface, Id, available, left?.Natural, right?.Natural,
            title ? 6 : 12, left?.Minimum ?? 0, right?.Minimum ?? 0);
        Body.Width = Layout.Size.Width;
        Body.Height = Layout.Size.Height;
        if (left != null && Layout.Left is { } leading)
            row.Children.Add(left.Arrange(leading, reduceMotion, elapsed, previous?.Left));
        // In a narrow title give each segment the whole line in turn.
        // Reflow keeps both reading positions, even if they now fit together.
        long rightAt = Layout.Sequential ? left!.Dwell : 0;
        if (Layout.Sequential && previous is { RightAt: > 0 } && elapsed >= previous.RightAt) rightAt = previous.RightAt;
        long rightElapsed = previous == null ? 0 : Math.Max(elapsed, previous.RightAt) - previous.RightOrigin;
        long origin = Math.Max(elapsed, rightAt) - rightElapsed;
        if (right != null && Layout.Right is { } trailing)
            row.Children.Add(right.Arrange(trailing, reduceMotion, rightElapsed, previous?.Right).Gap(Layout.Spacing));
        if (heading == null) Body.Children.Add(row);
        else if (title)
        {
            Body.Width += heading.Width + 10;
            Body.Children.Add(Inline(heading.Gap(0, 0, 10), row));
        }
        else
        {
            Body.Height += heading.Height;
            Body.Width = Math.Max(Body.Width, heading.Width);
            row.HorizontalAlignment = HorizontalAlignment.Center;
            Body.Children.Add(Stack(heading, row));
        }
        State = new(Id, left?.Reading, right?.Reading, rightAt, origin);
        Duration = Math.Max(item.MinimumDuration, Math.Max(left?.Dwell ?? 0, origin + (right?.Dwell ?? 0)));
        SelectSegments(elapsed);
    }

    internal long? Show(long elapsed)
    {
        SelectSegments(elapsed);
        if (elapsed < State.RightAt) return left?.Show(elapsed) ?? State.RightAt;
        long? b = right?.Show(elapsed - State.RightOrigin) + State.RightOrigin;
        if (Layout.Sequential) return b;
        long? a = left?.Show(elapsed);
        return a.HasValue && b.HasValue ? Math.Min(a.Value, b.Value) : a ?? b;
    }

    private void SelectSegments(long elapsed)
    {
        if (!Layout.Sequential) return;
        bool first = elapsed < State.RightAt;
        row.Children[0].Visibility = first ? Visibility.Visible : Visibility.Collapsed;
        row.Children[1].Visibility = first ? Visibility.Collapsed : Visibility.Visible;
    }

    internal void Stop()
    {
        left?.Stop();
        right?.Stop();
    }

    internal bool Update(CompactNotice notice) =>
        (left == null || left.Update(notice.Left!)) && (right == null || right.Update(notice.Right!));

    private sealed class Segment
    {
        private readonly TextBlock? icon, text, value;
        private readonly string? originalText;
        private readonly Border? progress;
        private readonly ScaleTransform? fill;
        private readonly double fixedWidth, gap;
        private readonly DpiScale dpi;
        private TranslateTransform? translation;
        internal NoticeReading? Reading { get; private set; }
        internal long Dwell => Reading is { Overflows: true } or { Duration: > 3000 } ? Reading.Duration : 1600;
        internal Size Natural { get; }
        internal double Minimum { get; }

        internal Segment(NoticeSegment content, bool title, DpiScale dpi)
        {
            this.dpi = dpi;
            originalText = content.Text;
            double font = title ? 12 : 13;
            gap = title ? 4 : 6;
            double width = 0;
            int count = 0;
            if (content.Icon is { } symbol)
            {
                icon = Glyph(symbol switch
                {
                    NoticeIcon.Download => "\uE896", NoticeIcon.Check => "\uE73E", NoticeIcon.Warning => "\uE7BA",
                    NoticeIcon.Timer => "\uE916", _ => "\uE946"
                }, 14, symbol == NoticeIcon.Warning ? Paint(0xF2B865) : Accent);
                icon.Width = 16;
                width += icon.Width;
                count++;
            }
            if (content.Text is { } message)
            {
                text = Caption(message, font, Ink, true);
                Measure(text);
                count++;
            }
            if (content.Progress is { } fraction)
            {
                fill = new ScaleTransform(fraction, 1);
                var bar = Block(Accent, 2);
                bar.RenderTransform = fill;
                progress = Block(Paint(0x424446), 2, bar);
                progress.Height = 4;
                progress.Width = title ? 16 : 34;
                progress.VerticalAlignment = VerticalAlignment.Center;
                width += progress.Width;
                count++;
            }
            if (content.Value is { } number)
            {
                TextBlock Digits(string label)
                {
                    var block = Caption(label, font, Accent, true);
                    block.TextAlignment = TextAlignment.Right;
                    Typography.SetNumeralAlignment(block, FontNumeralAlignment.Tabular);
                    return block;
                }
                value = Digits(number);
                double reserve = Math.Max(Measure(Digits("100%")), Measure(value));
                value.MinWidth = reserve;
                width += reserve;
                count++;
            }
            fixedWidth = width + gap * Math.Max(0, count - 1);
            double label = text != null ? Math.Ceiling(text.DesiredSize.Width) + 1 : 0;
            Natural = new Size(fixedWidth + label, 21);
            Minimum = fixedWidth + Math.Min(22, label);

            double Measure(TextBlock block)
            {
                block.TextTrimming = TextTrimming.None;
                TextOptions.SetTextFormattingMode(block, TextFormattingMode.Display);
                VisualTreeHelper.SetRootDpi(block, dpi);
                block.Measure(new Size(double.PositiveInfinity, double.PositiveInfinity));
                return Math.Ceiling(block.DesiredSize.Width) + 1;
            }
        }

        internal FrameworkElement Arrange(Size size, bool reduceMotion, long elapsed, NoticeReading? previous)
        {
            var row = Inline();
            void Add(FrameworkElement child) => row.Children.Add(child.Gap(row.Children.Count == 0 ? 0 : gap));
            if (icon != null) Add(icon);
            if (text != null)
            {
                double room = Math.Max(Minimum, size.Width) - fixedWidth;
                var clip = new Canvas { Width = room, Height = 21, ClipToBounds = true };
                var probe = Caption("", text.FontSize, Ink, true);
                probe.TextTrimming = TextTrimming.None;
                TextOptions.SetTextFormattingMode(probe, TextFormattingMode.Display);
                VisualTreeHelper.SetRootDpi(probe, dpi);
                double Measure(string value)
                {
                    if (value == text.Text) return Natural.Width - fixedWidth;
                    probe.Text = value;
                    probe.Measure(new Size(double.PositiveInfinity, double.PositiveInfinity));
                    return Math.Ceiling(probe.DesiredSize.Width) + 1;
                }
                Reading = NoticeReading.Plan(text.Text, room, Measure, reduceMotion, previous, elapsed);
                Canvas.SetTop(text, Math.Max(0, (clip.Height - text.DesiredSize.Height) / 2));
                var frame = Reading.At(elapsed);
                text.Text = frame.Text;
                if (Reading.Distance > 0)
                {
                    translation = new TranslateTransform(-frame.Offset, 0);
                    text.RenderTransform = translation;
                }
                clip.Children.Add(text);
                Add(clip);
            }
            if (progress != null) Add(progress);
            if (value != null)
            {
                Add(new Viewbox { Width = value.MinWidth, Height = 21,
                    StretchDirection = StretchDirection.DownOnly, Child = value });
            }
            // On an extremely narrow screen retain every fixed component.
            return new Viewbox { Width = size.Width, Height = size.Height,
                StretchDirection = StretchDirection.DownOnly, Child = row };
        }

        internal long? Show(long elapsed)
        {
            if (Reading == null || text == null) return null;
            var frame = Reading.At(elapsed);
            if (translation != null)
            {
                translation.BeginAnimation(TranslateTransform.XProperty, null);
                translation.X = -frame.Offset;
                long delay = Math.Max(0, Reading.MotionStart - elapsed);
                long travel = Reading.MotionEnd - elapsed - delay;
                if (travel > 0)
                {
                    var scroll = new DoubleAnimation(-frame.Offset, -Reading.Distance, TimeSpan.FromMilliseconds(travel))
                    {
                        BeginTime = TimeSpan.FromMilliseconds(delay)
                    };
                    translation.BeginAnimation(TranslateTransform.XProperty, scroll);
                }
            }
            else if (text.Text != frame.Text) text.Text = frame.Text;
            return frame.NextPageAt;
        }

        internal void Stop()
        {
            translation?.BeginAnimation(TranslateTransform.XProperty, null);
            text?.BeginAnimation(UIElement.OpacityProperty, null);
        }

        internal bool Update(NoticeSegment content)
        {
            if (originalText != content.Text || (value == null) != (content.Value == null) ||
                (fill == null) != (content.Progress == null)) return false;
            if (value != null) value.Text = content.Value;
            if (fill != null) fill.ScaleX = content.Progress!.Value;
            return true;
        }
    }
}
