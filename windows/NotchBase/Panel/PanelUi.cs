using System;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Animation;
using NotchBase.SDK;

namespace NotchBase.Desktop;

internal static partial class PanelUi
{
    private static readonly ResourceDictionary Theme = new()
    {
        Source = new Uri("pack://application:,,,/NotchBase;component/Panel/PanelTheme.xaml")
    };
    public static Style ScrollStyle => (Style)Theme["IslandScroll"];

    public static Button Tap(object content, string title, Action action,
        double width = double.NaN, double height = 28, Brush? fill = null, double radius = 14) =>
        ModuleCardUI.Tap(content, title, action, width, height, fill, radius);

    public static Button Tool(string symbol, string title, Action action, bool selected = false, double edge = 26) =>
        ModuleCardUI.Tool(symbol, title, action, selected, edge);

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

    public static FrameworkElement Empty(string symbol, string title, string detail, string label, Action action) =>
        ModuleCardUI.Empty(symbol, title, detail, label, action);

    public static DoubleAnimation Ease(double from, double to, int ms, bool exit = false) =>
        ModuleCardUI.Ease(from, to, ms, exit);
}
