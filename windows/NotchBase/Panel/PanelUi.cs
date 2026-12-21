using System;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Animation;

namespace NotchBase.Desktop;

internal static class PanelUi
{
    public static readonly Brush Ink = Paint(0xF6F7F8), Soft = Paint(0xBFC0C3), Muted = Paint(0x96979B),
        Accent = Paint(0x00D9C4), Panel = Paint(0x151515), Row = Paint(0x232323),
        Edge = Paint(0x292929), Active = Paint(0x19302D), Faint = Paint(0x171F1E);
    public static readonly FontFamily TextFace = new("Segoe UI Variable Text, Segoe UI, Microsoft YaHei UI");
    public static readonly FontFamily Symbols = new("Segoe Fluent Icons, Segoe MDL2 Assets");
    private static readonly ResourceDictionary Theme = new()
    {
        Source = new Uri("pack://application:,,,/NotchBase;component/Panel/PanelTheme.xaml")
    };
    public static Style ScrollStyle => (Style)Theme["IslandScroll"];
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

    public static T Gap<T>(this T element, double l, double t = 0, double r = 0, double b = 0) where T : FrameworkElement
    {
        element.Margin = new Thickness(l, t, r, b);
        return element;
    }

    public static Border Block(Brush fill, double radius, UIElement? child = null) =>
        new() { Background = fill, CornerRadius = new CornerRadius(radius), Child = child };

    public static Button Tap(object content, string title, Action action,
        double width = double.NaN, double height = 28, Brush? fill = null, double radius = 14)
    {
        var button = new Button
        {
            Content = content, Style = (Style)Theme["IslandButton"], Tag = new CornerRadius(radius),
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

    public static Border Card(string icon, string title, FrameworkElement content, Action? configure)
    {
        UIElement? menu = configure == null ? null :
            Tap(Glyph("\uE713", 12, Muted), title + "设置", configure, 23, 22, Brushes.Transparent);
        var name = Caption(title, 12, Soft, true);
        var head = Line(name, Glyph(icon, 13, Soft).Gap(1, 0, 8), menu);
        head.Height = 22;
        var card = Block(Panel, 15, Stack(head.Gap(0, 0, 0, 7), content));
        card.Padding = new Thickness(12, 8, 12, 12);
        card.BorderBrush = Edge;
        card.BorderThickness = new Thickness(1);
        AutomationProperties.SetName(card, title);
        return card;
    }

    public static FrameworkElement Empty(string symbol, string title, string detail, string label, Action action)
    {
        var row = Line(Stack(Caption(title, 12, Ink, true), Caption(detail, 11, Muted).Gap(0, 3)),
            Glyph(symbol, 19, Accent).Gap(0, 0, 10), Tap(label, label, action).Gap(8));
        row.VerticalAlignment = VerticalAlignment.Center;
        var dashed = new System.Windows.Shapes.Rectangle
        {
            RadiusX = 10, RadiusY = 10, Stroke = Paint(0x265D55), StrokeThickness = 1,
            StrokeDashArray = new DoubleCollection { 5, 4 }, IsHitTestVisible = false
        };
        var box = new Grid { Height = 62 };
        box.Children.Add(Block(Faint, 10));
        box.Children.Add(dashed);
        box.Children.Add(row.Gap(12, 0, 12));
        return box;
    }

    public static DoubleAnimation Ease(double from, double to, int ms, bool exit = false) => new(from, to,
        TimeSpan.FromMilliseconds(ms))
    {
        EasingFunction = new CubicEase { EasingMode = exit ? EasingMode.EaseInOut : EasingMode.EaseOut },
        FillBehavior = FillBehavior.Stop
    };
}
