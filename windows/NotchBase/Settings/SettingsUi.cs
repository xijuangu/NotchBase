using System;
using System.Collections.Generic;
using System.Linq;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using NotchBase.Core;

namespace NotchBase.Desktop;

internal static class SettingsUi
{
    public static readonly Thickness Gap = new(8, 0, 0, 0);

    public static TextBlock Label(string text, double size = 14, string color = "Ink", bool strong = false)
    {
        var label = new TextBlock
        {
            Text = text, FontSize = size, FontWeight = strong ? FontWeights.SemiBold : FontWeights.Normal,
            VerticalAlignment = VerticalAlignment.Center, TextWrapping = TextWrapping.Wrap
        };
        label.SetResourceReference(TextBlock.ForegroundProperty, color);
        return label;
    }

    public static TextBlock Glyph(string symbol, double size = 15)
    {
        var glyph = new TextBlock { Text = symbol, VerticalAlignment = VerticalAlignment.Center, FontSize = size };
        glyph.SetResourceReference(TextBlock.FontFamilyProperty, "Symbols");
        return glyph;
    }

    public static Border Badge(ModuleInfo module, bool enabled = true)
    {
        var glyph = Glyph(module.Icon, 17);
        glyph.HorizontalAlignment = HorizontalAlignment.Center;
        glyph.SetResourceReference(TextBlock.ForegroundProperty, enabled ? "Deep" : "Muted");
        var box = new Border
        {
            Width = 36, Height = 36, CornerRadius = new(10), Margin = new(0, 0, 12, 0),
            Child = glyph, VerticalAlignment = VerticalAlignment.Center
        };
        box.SetResourceReference(Border.BackgroundProperty, enabled ? "Mint" : "Wash");
        return box;
    }

    public static StackPanel Inline(params UIElement[] controls)
    {
        var stack = new StackPanel { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center };
        foreach (var item in controls) stack.Children.Add(item);
        return stack;
    }

    public static DockPanel Pair(UIElement content, FrameworkElement actions)
    {
        var row = new DockPanel();
        DockPanel.SetDock(actions, Dock.Right);
        actions.VerticalAlignment = VerticalAlignment.Center;
        row.Children.Add(actions);
        row.Children.Add(content);
        return row;
    }

    public static StackPanel Caption(string title, string? detail = null, bool brief = false)
    {
        var stack = new StackPanel { VerticalAlignment = VerticalAlignment.Center, Margin = new(0, 0, 10, 0) };
        var name = Label(title, strong: true);
        name.TextTrimming = TextTrimming.CharacterEllipsis;
        name.TextWrapping = TextWrapping.NoWrap;
        name.ToolTip = title;
        stack.Children.Add(name);
        if (!string.IsNullOrWhiteSpace(detail))
        {
            var info = Label(detail, 12.5, "Muted");
            info.Margin = new(0, 3, 0, 0);
            if (brief)
            {
                info.MaxHeight = 38;
                info.TextTrimming = TextTrimming.CharacterEllipsis;
                info.ToolTip = detail;
            }
            stack.Children.Add(info);
        }
        return stack;
    }

    public static StackPanel Heading(string title, string? note = null)
    {
        var group = Inline(Label(title, 15, strong: true));
        if (!string.IsNullOrEmpty(note))
        {
            var tag = Label(note, 12.5, "Muted");
            tag.Margin = Gap;
            group.Children.Add(tag);
        }
        return group;
    }

    public static Border Group(IEnumerable<FrameworkElement> rows, double inset = 14, double verticalPadding = 10)
    {
        var stack = new StackPanel();
        foreach (var row in rows)
        {
            if (stack.Children.Count > 0)
            {
                var line = new Border { Height = 1, Margin = new(inset, 0, 14, 0) };
                line.SetResourceReference(Border.BackgroundProperty, "Edge");
                stack.Children.Add(line);
            }
            row.Margin = new(13, verticalPadding, 12, verticalPadding);
            row.MinHeight = 32;
            stack.Children.Add(row);
        }
        var group = new Border
        {
            BorderThickness = new(1), CornerRadius = new(13), Child = stack,
            Margin = new(0, 7, 0, 18)
        };
        group.SetResourceReference(Border.BorderBrushProperty, "Edge");
        return group;
    }

    public static Button ButtonFor(string caption, Action action, string symbol = "", string style = "Action",
                                   string? name = null)
    {
        var button = new Button();
        button.SetResourceReference(FrameworkElement.StyleProperty, style);
        if (symbol == "") button.Content = caption;
        else if (caption == "")
        {
            button.Content = Glyph(symbol);
            button.ToolTip = name;
            button.Padding = new(6, 4, 6, 4);
        }
        else
        {
            var icon = Glyph(symbol, 14);
            icon.Margin = new(0, 0, 7, 0);
            button.Content = Inline(icon, new TextBlock { Text = caption, VerticalAlignment = VerticalAlignment.Center });
        }
        AutomationProperties.SetName(button, name ?? caption);
        button.Click += (_, _) => action();
        return button;
    }

    public static CheckBox Switch(string name, bool current, Action<bool> apply)
    {
        var toggle = new CheckBox { IsChecked = current };
        toggle.SetResourceReference(FrameworkElement.StyleProperty, "Switch");
        AutomationProperties.SetName(toggle, name);
        toggle.Checked += (_, _) => apply(true);
        toggle.Unchecked += (_, _) => apply(false);
        return toggle;
    }

    public static ComboBox Choice<T>(string name, T value, IEnumerable<(T Key, string Text)> options,
                                      Action<T> apply, double width = 130) where T : notnull
    {
        var values = options.ToList();
        var picker = new ComboBox { Width = width, ItemsSource = values.Select(o => o.Text).ToList() };
        picker.SetResourceReference(FrameworkElement.StyleProperty, "Choice");
        AutomationProperties.SetName(picker, name);
        picker.SelectedIndex = values.FindIndex(o => EqualityComparer<T>.Default.Equals(value, o.Key));
        picker.SelectionChanged += (_, _) =>
        {
            if (picker.SelectedIndex >= 0) apply(values[picker.SelectedIndex].Key);
        };
        // Let the container scroll without silently changing a closed page picker.
        picker.PreviewMouseWheel += (_, e) =>
        {
            if (picker.IsDropDownOpen) return;
            e.Handled = true;
            if (VisualTreeHelper.GetParent(picker) is UIElement parent)
                parent.RaiseEvent(new MouseWheelEventArgs(e.MouseDevice, e.Timestamp, e.Delta)
                {
                    RoutedEvent = UIElement.MouseWheelEvent, Source = parent
                });
        };
        return picker;
    }
}
