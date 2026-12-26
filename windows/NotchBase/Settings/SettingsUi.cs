using System;
using System.Collections.Generic;
using System.Windows;
using System.Windows.Controls;
using NotchBase.Core;
using NotchBase.SDK;

namespace NotchBase.Desktop;

internal static class SettingsUi
{
    public static readonly Thickness Gap = new(8, 0, 0, 0);

    public static TextBlock Label(string text, double size = 14, string color = "Ink", bool strong = false) =>
        ModuleSettingsUI.Label(text, size, color, strong);

    public static TextBlock Glyph(string symbol, double size = 15) => ModuleSettingsUI.Glyph(symbol, size);

    public static Border Badge(ModuleInfo module, bool enabled = true) => ModuleSettingsUI.Badge(module.Icon, enabled);

    public static StackPanel Inline(params UIElement[] controls) => ModuleSettingsUI.Inline(controls);

    public static DockPanel Pair(UIElement content, FrameworkElement actions) => ModuleSettingsUI.Pair(content, actions);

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

    public static Border Group(IEnumerable<FrameworkElement> rows, double inset = 14, double verticalPadding = 10) =>
        ModuleSettingsUI.Group(rows, inset, verticalPadding);

    public static Button ButtonFor(string caption, Action action, string symbol = "", string style = "Action",
                                   string? name = null)
    {
        if (style != "Nav") return ModuleSettingsUI.ButtonFor(caption, action, symbol, style, name);
        var button = ModuleSettingsUI.ButtonFor(caption, action, symbol, name: name);
        button.SetResourceReference(FrameworkElement.StyleProperty, "Nav");
        return button;
    }

    public static CheckBox Switch(string name, bool current, Action<bool> apply) =>
        ModuleSettingsUI.Switch(name, current, apply);

    public static ComboBox Choice<T>(string name, T value, IEnumerable<(T Key, string Text)> options,
                                      Action<T> apply, double width = 130) where T : notnull =>
        ModuleSettingsUI.Choice(name, value, options, apply, width);
}
