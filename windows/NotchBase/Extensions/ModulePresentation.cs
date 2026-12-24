using System;
using System.Collections.Generic;
using System.Linq;
using NotchBase.Core;
using NotchBase.SDK;

namespace NotchBase.Desktop;

internal sealed partial class ExtensionCatalog
{
    public Func<string, bool>? Reveal { private get; set; }
    private bool presenting;

    private bool TryReveal(string id) => !disposed && !presenting && Reveal?.Invoke(id) == true;

    // The first measurement (including the collapse animation) needs the latest value before
    // presenting the new view. Visibility callbacks can then update it in place.
    internal string? IndicatorText(string id) => entries.GetValueOrDefault(id)?.Context?.Label;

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
        internal string? Label { get; private set; }
        private bool visible;
        public bool IsVisible => Current && visible;
        public event Action<bool>? VisibilityChanged;
        public event Action? Resumed;
        public bool RequestReveal() => Current && reveal?.Invoke(id) == true;

        public void SetCompactText(string? text)
        {
            if (!Current) return;
            string? value = PluginFile.CompactLabel(text);
            if (Label == value) return;
            Label = value;
            display?.Invoke(id, Label);
        }

        public void Present(bool shown, Action<string, string?>? compact)
        {
            // A new view needs the latest value even if the module stayed visible.
            display = shown ? compact : null;
            display?.Invoke(id, Label);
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
