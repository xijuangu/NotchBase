using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Documents;
using System.Windows.Media;

namespace NotchBase.SDK;

/// <summary>Small WPF building blocks for the dark panel. Each call creates a new control.</summary>
public static class ModuleUI
{
    private static SolidColorBrush Ink(byte r, byte g, byte b)
    {
        var brush = new SolidColorBrush(Color.FromRgb(r, g, b));
        brush.Freeze();
        return brush;
    }

    private static readonly Brush Accent = Ink(36, 214, 186);
    private static readonly Brush Muted = Ink(194, 198, 202);
    private static readonly Brush Surface = Ink(48, 50, 52);
    private static readonly Brush Warning = Ink(255, 189, 100);

    public static TextBlock Metric(string text, string label)
    {
        var value = new TextBlock { Text = text, FontSize = 22, FontWeight = FontWeights.SemiBold,
            Foreground = Brushes.White, TextTrimming = TextTrimming.CharacterEllipsis, VerticalAlignment = VerticalAlignment.Center };
        Typography.SetNumeralAlignment(value, FontNumeralAlignment.Tabular);
        AutomationProperties.SetName(value, label);
        return value;
    }

    public static TextBlock Status(string text, bool warning = false) => new()
    {
        Text = text, Foreground = warning ? Warning : Muted, FontSize = 12,
        TextWrapping = TextWrapping.Wrap, VerticalAlignment = VerticalAlignment.Center
    };

    public static ProgressBar Progress(double fraction, string label)
    {
        var bar = new ProgressBar { Minimum = 0, Maximum = 1, Height = 5, BorderThickness = new Thickness(0),
            Foreground = Accent, Background = Surface, Value = double.IsFinite(fraction) ? Math.Clamp(fraction, 0, 1) : 0 };
        AutomationProperties.SetName(bar, label);
        return bar;
    }

    public static Button ActionButton(string title, Action action, bool primary = false)
    {
        var button = new Button
        {
            Content = title, Height = 30, MinWidth = 48, Padding = new Thickness(12, 0, 12, 0),
            FontSize = 12, FontWeight = FontWeights.SemiBold, Foreground = primary ? Brushes.Black : Brushes.White,
            Background = primary ? Accent : Surface, HorizontalContentAlignment = HorizontalAlignment.Center,
            Template = RoundedButton()
        };
        button.Click += (_, _) => action();
        AutomationProperties.SetName(button, title);
        return button;
    }

    private static ControlTemplate RoundedButton()
    {
        var border = new FrameworkElementFactory(typeof(Border));
        border.SetValue(Border.CornerRadiusProperty, new CornerRadius(15));
        border.SetValue(Border.BackgroundProperty, new TemplateBindingExtension(Control.BackgroundProperty));
        border.SetValue(Border.PaddingProperty, new TemplateBindingExtension(Control.PaddingProperty));
        var content = new FrameworkElementFactory(typeof(ContentPresenter));
        content.SetValue(FrameworkElement.VerticalAlignmentProperty, VerticalAlignment.Center);
        content.SetValue(FrameworkElement.HorizontalAlignmentProperty, new TemplateBindingExtension(Control.HorizontalContentAlignmentProperty));
        border.AppendChild(content);
        var result = new ControlTemplate(typeof(Button)) { VisualTree = border };
        void Tint(DependencyProperty property, bool enabled, double opacity)
        {
            var trigger = new Trigger { Property = property, Value = enabled };
            trigger.Setters.Add(new Setter(UIElement.OpacityProperty, opacity));
            result.Triggers.Add(trigger);
        }
        Tint(UIElement.IsMouseOverProperty, true, .88);
        Tint(Button.IsPressedProperty, true, .65);
        Tint(UIElement.IsEnabledProperty, false, .45);
        return result;
    }
}
