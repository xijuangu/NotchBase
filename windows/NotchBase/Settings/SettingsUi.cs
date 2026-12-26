using System.Windows;
using System.Windows.Controls;
using static NotchBase.SDK.ModuleSettingsUI;

namespace NotchBase.Desktop;

internal static class SettingsUi
{
    public static readonly Thickness Gap = new(8, 0, 0, 0);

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
            var info = Label(detail, 12.5, Tone.Muted);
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
            var tag = Label(note, 12.5, Tone.Muted);
            tag.Margin = Gap;
            group.Children.Add(tag);
        }
        return group;
    }
}
