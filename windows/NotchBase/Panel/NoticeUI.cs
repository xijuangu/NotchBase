using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using NotchBase.SDK;

namespace NotchBase.Desktop;

// Shared by the desktop host and the standalone Module Kit preview.
internal static partial class PanelUi
{
    public static readonly Brush Ink = ModuleCardUI.Ink, Soft = ModuleCardUI.Soft, Muted = ModuleCardUI.Muted,
        Accent = ModuleCardUI.Accent, Panel = ModuleCardUI.Panel, Row = ModuleCardUI.Row,
        Edge = ModuleCardUI.Edge, Active = ModuleCardUI.Active, Faint = ModuleCardUI.Faint;
    public static readonly FontFamily TextFace = ModuleCardUI.TextFace, Symbols = ModuleCardUI.Symbols;

    public static Brush Paint(int rgb) => ModuleCardUI.Paint(rgb);
    public static TextBlock Caption(string text, double size = 12, Brush? ink = null, bool strong = false) =>
        ModuleCardUI.Caption(text, size, ink, strong);
    public static TextBlock Glyph(string icon, double size = 14, Brush? color = null) =>
        ModuleCardUI.Glyph(icon, size, color);
    public static StackPanel Stack(params UIElement[] items) => ModuleCardUI.Stack(items);
    public static StackPanel Inline(params UIElement[] items) => ModuleCardUI.Inline(items);
    public static DockPanel Line(UIElement center, UIElement? left = null, UIElement? right = null) =>
        ModuleCardUI.Line(center, left, right);
    public static T Gap<T>(this T element, double l, double t = 0, double r = 0, double b = 0) where T : FrameworkElement =>
        ModuleCardUI.Gap(element, l, t, r, b);
    public static Border Block(Brush fill, double radius, UIElement? child = null) =>
        ModuleCardUI.Block(fill, radius, child);
}
