using System;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Documents;
using System.Windows.Media;
using NotchBase.SDK;
using static NotchBase.Desktop.PanelUi;

namespace NotchBase.Desktop;

// The same WPF elements measure and display the native module's current status.
internal sealed class IndicatorLine
{
    internal const double MaxWidth = 412, Height = 31;
    internal static double Inset(bool paired) => paired ? 8 : 12;
    private const double Gap = 6;
    private readonly string title;
    private readonly TextBlock icon, text;
    private readonly DockPanel row;
    private readonly IModuleLayoutProvider? provider;
    internal Grid Body { get; } = new() { ClipToBounds = true, UseLayoutRounding = true };

    internal IndicatorLine(string title, string symbol, DpiScale dpi, IModuleLayoutProvider? provider)
    {
        this.title = title;
        this.provider = provider;
        VisualTreeHelper.SetRootDpi(Body, dpi);
        TextOptions.SetTextFormattingMode(Body, TextFormattingMode.Display);
        icon = Glyph(symbol, 13, Accent);
        text = Caption(title, 12, Ink, true);
        Typography.SetNumeralAlignment(text, FontNumeralAlignment.Tabular);
        row = Line(text, icon.Gap(0, 0, Gap));
        row.HorizontalAlignment = HorizontalAlignment.Center;
        row.VerticalAlignment = VerticalAlignment.Center;
        Body.Children.Add(row);
    }

    internal bool Update(string? label)
    {
        string next = label ?? title;
        if (text.Text == next) return false;
        text.Text = next;
        return true;
    }

    private Size Measure(double height)
    {
        text.Visibility = Visibility.Visible;
        icon.Margin = new Thickness(0, 0, Gap, 0);
        row.Measure(new Size(double.PositiveInfinity, double.PositiveInfinity));
        // Cover the final device pixel when a fractional monitor scale rounds the frame.
        return new Size(Math.Ceiling(row.DesiredSize.Width) + 1, height);
    }

    private void Fit(Size size)
    {
        Body.Width = size.Width;
        Body.Height = size.Height;
        bool fits = size.Width >= icon.DesiredSize.Width + Math.Min(12, text.DesiredSize.Width);
        text.Visibility = fits ? Visibility.Visible : Visibility.Collapsed;
        if (!fits) icon.Margin = new Thickness(0);
    }

    internal static ModuleCompactLayout Arrange(Size bounds, IndicatorLine? left, IndicatorLine? right, bool paired)
    {
        double padding = Inset(paired) * (paired ? 4 : 2);
        var available = new Size(Math.Max(0, bounds.Width - padding), Math.Max(0, bounds.Height - 10));
        // Built-in dashboards reserve stable space for changing metrics and time.
        Size Natural(IndicatorLine? item) => item?.Measure(available.Height) ?? new Size(paired ? 88 : 126, available.Height);
        var result = paired
            ? ModuleCompactLayout.Indicators(left?.provider, right?.provider, available, Natural(left), Natural(right), 0)
            : ModuleCompactLayout.Resolve(left?.provider, ModuleSurface.Indicator, null, available,
                Natural(left), null, 0, leftMinimum: 16);
        if (result.Left is { } a) left?.Fit(a);
        if (result.Right is { } b) right?.Fit(b);
        return result;
    }
}
