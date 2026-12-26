using System;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Animation;

namespace NotchBase.SDK;

// Load from the SDK assembly on the calling WPF dispatcher. No application-level resources are required.
internal static class ModuleTheme
{
    [ThreadStatic] private static ResourceDictionary? resources;
    internal static ResourceDictionary Resources => resources ??= new ResourceDictionary
    {
        Source = new Uri("/NotchBase.SDK;component/ModuleTheme.xaml", UriKind.Relative)
    };
}

/// <summary>Dark panel controls, fonts and colors for cards and compact views. Requires NotchBase 2.10.</summary>
public static class ModuleCardUI
{
    public static readonly Brush Ink = Paint(0xF6F7F8), Soft = Paint(0xBFC0C3), Muted = Paint(0x96979B),
        Accent = Paint(0x00D9C4), Panel = Paint(0x151515), Row = Paint(0x232323),
        Edge = Paint(0x292929), Active = Paint(0x19302D), Faint = Paint(0x171F1E);
    public static readonly FontFamily TextFace = new("Segoe UI Variable Text, Segoe UI, Microsoft YaHei UI");
    public static readonly FontFamily Symbols = new("Segoe Fluent Icons, Segoe MDL2 Assets");

    public static Brush Paint(int rgb)
    {
        var brush = new SolidColorBrush(Color.FromRgb((byte)(rgb >> 16), (byte)(rgb >> 8), (byte)rgb));
        brush.Freeze();
        return brush;
    }

    public static TextBlock Caption(string text, double size = 12, Brush? ink = null, bool strong = false) => new()
    {
        Text = text,
        FontFamily = TextFace,
        FontSize = size,
        Foreground = ink ?? Ink,
        FontWeight = strong ? FontWeights.SemiBold : FontWeights.Normal,
        VerticalAlignment = VerticalAlignment.Center,
        TextTrimming = TextTrimming.CharacterEllipsis
    };

    public static TextBlock Glyph(string icon, double size = 14, Brush? color = null)
    {
        var text = Caption(icon, size, color ?? Soft);
        text.FontFamily = Symbols;
        text.HorizontalAlignment = HorizontalAlignment.Center;
        return text;
    }

    public static StackPanel Stack(params UIElement[] items)
    {
        var stack = new StackPanel();
        foreach (var item in items) stack.Children.Add(item);
        return stack;
    }

    public static StackPanel Inline(params UIElement[] items)
    {
        var stack = Stack(items);
        stack.Orientation = Orientation.Horizontal;
        stack.VerticalAlignment = VerticalAlignment.Center;
        return stack;
    }

    public static DockPanel Line(UIElement center, UIElement? left = null, UIElement? right = null)
    {
        var row = new DockPanel { LastChildFill = true };
        if (left != null) { DockPanel.SetDock(left, Dock.Left); row.Children.Add(left); }
        if (right != null) { DockPanel.SetDock(right, Dock.Right); row.Children.Add(right); }
        row.Children.Add(center);
        return row;
    }

    /// <summary>Set the margin in logical pixels and return the same element.</summary>
    public static T Gap<T>(T element, double l, double t = 0, double r = 0, double b = 0) where T : FrameworkElement
    {
        element.Margin = new Thickness(l, t, r, b);
        return element;
    }

    public static Border Block(Brush fill, double radius, UIElement? child = null) =>
        new() { Background = fill, CornerRadius = new CornerRadius(radius), Child = child };

    /// <summary>A non-focusing panel button. The title is used by assistive technology.</summary>
    public static Button Tap(object content, string title, Action action,
        double width = double.NaN, double height = 28, Brush? fill = null, double radius = 14)
    {
        var button = new Button
        {
            Content = content, Style = (Style)ModuleTheme.Resources["IslandButton"], Tag = new CornerRadius(radius),
            Width = width, Height = height, Background = fill ?? Edge, Foreground = Ink,
            FontSize = 12, FontWeight = FontWeights.SemiBold,
            Padding = double.IsNaN(width) ? new Thickness(12, 0, 12, 0) : new Thickness(0)
        };
        button.Click += (_, _) => action();
        AutomationProperties.SetName(button, title);
        if (content is not string s || s != title) button.ToolTip = title;
        return button;
    }

    public static Button Tool(string symbol, string title, Action action, bool selected = false, double edge = 26) =>
        Tap(Glyph(symbol, 13, selected ? Accent : Soft), title, action, edge, edge, selected ? Active : Paint(0x191919));

    public static FrameworkElement Empty(string symbol, string title, string detail, string label, Action action)
    {
        var row = Line(Stack(Caption(title, 12, Ink, true), Gap(Caption(detail, 11, Muted), 0, 3)),
            Gap(Glyph(symbol, 19, Accent), 0, 0, 10), Gap(Tap(label, label, action), 8));
        row.VerticalAlignment = VerticalAlignment.Center;
        var dashed = new System.Windows.Shapes.Rectangle
        {
            RadiusX = 10, RadiusY = 10, Stroke = Paint(0x265D55), StrokeThickness = 1,
            StrokeDashArray = new DoubleCollection { 5, 4 }, IsHitTestVisible = false
        };
        var box = new Grid { Height = 62 };
        box.Children.Add(Block(Faint, 10));
        box.Children.Add(dashed);
        box.Children.Add(Gap(row, 12, 0, 12));
        return box;
    }

    public static DoubleAnimation Ease(double from, double to, int ms, bool exit = false) => new(from, to,
        TimeSpan.FromMilliseconds(ms))
    {
        EasingFunction = new CubicEase { EasingMode = exit ? EasingMode.EaseInOut : EasingMode.EaseOut },
        FillBehavior = FillBehavior.Stop
    };
}
