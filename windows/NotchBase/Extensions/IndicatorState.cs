using System;
using NotchBase.Core;
using NotchBase.SDK;

namespace NotchBase.Desktop;

// The preview and the installed module keep the latest complete value even while hidden.
internal sealed class IndicatorState
{
    internal CompactIndicator? Value { get; private set; }
    internal Action? Changed { get; set; }

    internal void SetText(string? text) =>
        Set(PluginFile.CompactLabel(text) is { } label ? new CompactIndicator(Text: label) : null);

    internal void Set(CompactIndicator? next)
    {
        if (next != null)
        {
            string? name = PluginFile.CompactLabel(next.Text);
            string? value = PluginFile.CompactLabel(next.Value);
            bool valid = (name != null || next.Text == null) && (value != null || next.Value == null) &&
                (next.Progress is null or (>= 0 and <= 1)) && Enum.IsDefined(next.Alignment) &&
                (next.Icon == null || PluginFile.DisplayIcon(next.Icon) == next.Icon);
            next = valid ? next with { Text = name, Value = value } : null;
        }
        if (next == Value) return;
        Value = next;
        Changed?.Invoke();
    }
}
