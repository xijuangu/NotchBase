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
    internal CompactIndicator? Indicator(string id) => entries.GetValueOrDefault(id)?.Context?.Indicator.Value;

    public void Present(IReadOnlyCollection<string> visible, Action<string, CompactIndicator?>? compact = null)
    {
        if (disposed || presenting || entries.Count == 0) return;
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
        if (disposed) return;
        foreach (var (id, entry) in entries.ToArray())
            if (entry.Context is { } owner && CurrentOwner(id, owner)) owner.Resume();
    }

    private sealed partial class Context : IModulePresentation, ICompactIndicatorHost
    {
        private Func<string, bool>? reveal;
        internal IndicatorState Indicator { get; } = new();
        private bool visible;
        public bool IsVisible => Current && visible;
        public event Action<bool>? VisibilityChanged;
        public event Action? Resumed;
        public bool RequestReveal() => Current && reveal?.Invoke(id) == true;

        public void SetCompactText(string? text)
        {
            if (Current) Indicator.SetText(text);
        }

        public void SetCompactIndicator(CompactIndicator? indicator)
        {
            if (Current) Indicator.Set(indicator);
        }

        public void InvalidateCompactLayout()
        {
            if (Current) Indicator.Changed?.Invoke();
        }

        public void Present(bool shown, Action<string, CompactIndicator?>? compact)
        {
            // A new view needs the latest value even if the module stayed visible.
            Indicator.Changed = shown && compact != null ? () => compact(id, Indicator.Value) : null;
            Indicator.Changed?.Invoke();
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
