using System;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Documents;
using System.Windows.Media;
using NotchBase.SDK;
using static NotchBase.Desktop.PanelUi;

namespace NotchBase.Desktop;

// The preview and the installed host measure the same WPF elements they display.
internal sealed class IndicatorLine
{
    internal const double MaxWidth = 412, Height = 31;
    internal static double Inset(bool paired) => paired ? 8 : 12;
    private const double Gap = 6;
    private readonly string title, symbol;
    private readonly TextBlock icon, text, value;
    private readonly Border progress;
    private readonly ScaleTransform fill = new(0, 1);
    private readonly DockPanel row;
    private readonly IModuleLayoutProvider? provider;
    private readonly Func<CompactIndicator?> read;
    private readonly FrameworkElement? custom;
    private CompactIndicator? status;
    private double naturalWidth;
    internal bool Measuring { get; private set; }
    internal Grid Body { get; } = new() { ClipToBounds = true, UseLayoutRounding = true };

    internal IndicatorLine(string title, string symbol, DpiScale dpi, IModuleLayoutProvider? provider,
        Func<CompactIndicator?> read, FrameworkElement? custom = null)
    {
        this.title = title;
        this.symbol = symbol;
        this.provider = provider;
        this.read = read;
        VisualTreeHelper.SetRootDpi(Body, dpi);
        TextOptions.SetTextFormattingMode(Body, TextFormattingMode.Display);
        icon = Glyph(symbol, 13, Accent);
        text = Caption(title, 12, Ink, true).Gap(Gap);
        value = Caption("", 12, Accent, true).Gap(Gap);
        Typography.SetNumeralAlignment(text, FontNumeralAlignment.Tabular);
        Typography.SetNumeralAlignment(value, FontNumeralAlignment.Tabular);
        var bar = Block(Accent, 2);
        bar.RenderTransform = fill;
        progress = Block(Paint(0x424446), 2, bar).Gap(Gap);
        progress.Height = 4;
        progress.Width = 32;
        progress.VerticalAlignment = VerticalAlignment.Center;
        row = Line(text, icon, Inline(value, progress));
        row.HorizontalAlignment = HorizontalAlignment.Center;
        row.VerticalAlignment = VerticalAlignment.Center;
        Body.Children.Add(row);
        if (custom != null)
        {
            this.custom = custom;
            custom.IsHitTestVisible = false;
            row.Visibility = Visibility.Collapsed;
            Body.Children.Add(custom);
        }
    }

    internal static FrameworkElement Label(double width, string title, string symbol, TextBlock? count = null)
    {
        var icon = Glyph(symbol, 13, Accent);
        if (width < 40) return icon;
        var line = Line(Caption(title, 12, Ink, true), icon.Gap(0, 0, Gap), count);
        line.HorizontalAlignment = HorizontalAlignment.Center;
        return line;
    }

    private void Update(CompactIndicator? next)
    {
        if (status == next) return;
        status = next;
        icon.Text = next?.Icon ?? symbol;
        text.Text = next == null ? title : next.Text ?? "";
        value.Text = next?.Value ?? "";
        fill.ScaleX = next?.Progress ?? 0;
        row.HorizontalAlignment = next?.Alignment switch
        {
            CompactAlignment.Leading => HorizontalAlignment.Left,
            CompactAlignment.Trailing => HorizontalAlignment.Right,
            _ => HorizontalAlignment.Center
        };
    }

    private IndicatorMeasurement Measure()
    {
        if (custom != null)
        {
            custom.Visibility = Visibility.Visible;
            custom.Measure(new Size(MaxWidth, Height - 10));
            var desired = custom.DesiredSize;
            return new IndicatorMeasurement(new Size(Math.Min(MaxWidth, Math.Ceiling(desired.Width)),
                Math.Min(Height - 10, Math.Ceiling(desired.Height))), provider,
                double.IsFinite(custom.Width) ? CompactWidth.Fixed(custom.Width) : CompactWidth.Automatic);
        }
        Update(read());
        text.Visibility = Visible(text.Text.Length > 0);
        value.Visibility = Visible(value.Text.Length > 0);
        progress.Visibility = Visible(status?.Progress != null);
        // A changed child can still have a parent with a valid cached measure until
        // WPF's next pass. Read each rendered element directly, including its margin.
        double height = 0;
        naturalWidth = 0;
        MeasurePart(icon);
        MeasurePart(text);
        MeasurePart(value);
        MeasurePart(progress);
        // Cover the final device pixel when a fractional monitor scale rounds the frame.
        var size = new Size(Math.Ceiling(naturalWidth) + 1, Math.Ceiling(height));
        return new IndicatorMeasurement(size, provider, status?.Width ?? default);

        void MeasurePart(FrameworkElement element)
        {
            element.Measure(new Size(double.PositiveInfinity, double.PositiveInfinity));
            naturalWidth += element.DesiredSize.Width;
            height = Math.Max(height, element.DesiredSize.Height);
        }
    }

    private static Visibility Visible(bool shown) => shown ? Visibility.Visible : Visibility.Collapsed;

    private void Fit(Size size)
    {
        if (custom != null)
        {
            Body.Width = size.Width;
            Body.Height = size.Height;
            bool tiny = size.Width < 40;
            custom.Visibility = Visible(!tiny);
            row.Visibility = Visible(tiny);
            text.Visibility = value.Visibility = progress.Visibility = Visibility.Collapsed;
            return;
        }
        // Authors may adapt content to the grant in LayoutDidChange. Fit the updated
        // value once within this grant instead of starting a feedback loop.
        if (read() != status) Measure();
        Body.Width = size.Width;
        Body.Height = size.Height;
        double room = size.Width - icon.DesiredSize.Width;
        // Drop the decorative bar before shortening the name. Keep the number intact.
        if (naturalWidth > size.Width) progress.Visibility = Visibility.Collapsed;
        if (value.DesiredSize.Width > room)
        {
            value.Visibility = text.Visibility = Visibility.Collapsed;
            return;
        }
        room -= value.DesiredSize.Width;
        if (room < Math.Min(Gap + 24, text.DesiredSize.Width)) text.Visibility = Visibility.Collapsed;
    }

    internal static ModuleCompactLayout Arrange(Size bounds, IndicatorLine? left, IndicatorLine? right, bool paired,
        ModuleCompactLayout? previous = null)
    {
        double padding = Inset(paired) * (paired ? 4 : 2);
        var available = new Size(Math.Max(0, bounds.Width - padding), Math.Max(0, bounds.Height - 10));
        // Keep the neighbouring built-in control stable even when a module changes
        // from a short number to a fixed width larger than its share of the screen.
        double reserved = paired ? Math.Min(88, Math.Floor(available.Width / 2)) : 126;
        IndicatorMeasurement Natural(IndicatorLine? item) => item?.Measure() ??
            new IndicatorMeasurement(new Size(reserved, available.Height), Width: CompactWidth.Fixed(reserved));
        if (left != null) left.Measuring = true;
        if (right != null) right.Measuring = true;
        try
        {
            var result = ModuleCompactLayout.Indicators(available, Natural(left), paired ? Natural(right) : null);
            if (result != previous) result.Deliver(left?.provider, right?.provider);
            if (result.Left is { } a) left?.Fit(a);
            if (result.Right is { } b) right?.Fit(b);
            return result;
        }
        finally
        {
            if (left != null) left.Measuring = false;
            if (right != null) right.Measuring = false;
        }
    }
}

// A preview uses plain containers in the same slots as the desktop's live buttons.
internal sealed class IndicatorStrip : Grid
{
    private readonly StackPanel buttons = Inline();
    private readonly Border divider = Block(Edge, .5);

    internal IndicatorStrip(double height)
    {
        Height = height;
        divider.HorizontalAlignment = HorizontalAlignment.Left;
        divider.Width = 1;
        divider.Height = 14;
        divider.IsHitTestVisible = false;
        Children.Add(buttons);
        Children.Add(divider);
    }

    internal void SetItems(FrameworkElement first, FrameworkElement? second = null)
    {
        buttons.Children.Clear();
        buttons.Children.Add(first);
        if (second != null) buttons.Children.Add(second);
        divider.Visibility = second == null ? Visibility.Collapsed : Visibility.Visible;
    }

    internal void Resize(ModuleCompactLayout layout, double limit)
    {
        double padding = 2 * IndicatorLine.Inset(layout.Right.HasValue);
        double width = layout.Left!.Value.Width + padding;
        ((FrameworkElement)buttons.Children[0]).Width = width;
        if (layout.Right is { } right)
        {
            divider.Margin = new Thickness(width - .5, 0, 0, 0);
            ((FrameworkElement)buttons.Children[1]).Width = right.Width + padding;
            width += right.Width + padding;
        }
        Width = Math.Min(limit, width);
    }
}
