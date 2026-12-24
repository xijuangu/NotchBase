using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;

namespace NotchBase.Desktop;

// Shared by the desktop host and the standalone Module Kit preview.
internal static partial class PanelUi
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

    public static T Gap<T>(this T element, double l, double t = 0, double r = 0, double b = 0) where T : FrameworkElement
    {
        element.Margin = new Thickness(l, t, r, b);
        return element;
    }

    public static Border Block(Brush fill, double radius, UIElement? child = null) =>
        new() { Background = fill, CornerRadius = new CornerRadius(radius), Child = child };
}
