using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Text;
using NotchBase.SDK;

namespace NotchBase.Desktop;

internal sealed partial class ExtensionCatalog
{
    public Func<string, bool>? Reveal { private get; set; }
    private bool presenting;

    private bool TryReveal(string id) => !disposed && !presenting && Reveal?.Invoke(id) == true;

    public void Present(IReadOnlyCollection<string> visible, Action<string, string?>? compact = null)
    {
        if (disposed || SafeMode || presenting || entries.Count == 0) return;
        presenting = true;
        try
        {
            foreach (var (id, entry) in entries)
                entry.Context?.Present(visible.Contains(id), compact);
        }
        finally { presenting = false; }
    }

    public void Resume()
    {
        if (disposed || SafeMode) return;
        foreach (var entry in entries.Values) entry.Context?.Resume();
    }

    private sealed partial class Context : IModulePresentation
    {
        private Func<string, bool>? reveal;
        private Action<string, string?>? display;
        private string? label;
        private bool visible;
        public bool IsVisible => Current && visible;
        public event Action<bool>? VisibilityChanged;
        public event Action? Resumed;
        public bool RequestReveal() => Current && reveal?.Invoke(id) == true;

        public void SetCompactText(string? text)
        {
            if (!Current) return;
            string? value = Valid(text) ? text!.Trim() : null;
            if (label == value) return;
            label = value;
            display?.Invoke(id, label);
        }

        private static bool Valid(string? text) => text is { Length: <= 24 } && !string.IsNullOrWhiteSpace(text) &&
            text.EnumerateRunes().All(c => c != Rune.ReplacementChar && Rune.GetUnicodeCategory(c) is not
                (UnicodeCategory.Control or UnicodeCategory.Format or UnicodeCategory.LineSeparator or
                UnicodeCategory.ParagraphSeparator or UnicodeCategory.OtherNotAssigned));

        public void Present(bool shown, Action<string, string?>? compact)
        {
            // A new view needs the latest value even if the module stayed visible.
            display = shown ? compact : null;
            display?.Invoke(id, label);
            if (shown == visible) return;
            visible = shown;
            try { VisibilityChanged?.Invoke(shown); }
            catch (Exception) { VisibilityChanged = null; notify("模块显示状态更新失败，请重新启用。"); }
        }

        public void Resume()
        {
            try { Resumed?.Invoke(); }
            catch (Exception) { Resumed = null; notify("模块唤醒失败，请重新启用。"); }
        }
    }
}
