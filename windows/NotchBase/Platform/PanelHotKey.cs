using System;
using System.Runtime.InteropServices;
using NotchBase.Core;

namespace NotchBase.Desktop;

// The island keeps its HWND even while hidden. Reserve a new combination
// before committing preferences, so a collision leaves the old one working.
internal sealed class PanelHotKey(nint window) : IDisposable
{
    internal const int Message = 0x0312;
    private const int NoRepeat = 0x4000;
    private int id = 1;
    private PanelShortcut? current;
    internal bool IsActive(nint token) => current.HasValue && token == id;

    internal string? Change(PanelShortcut? next, Func<bool> save)
    {
        if (next is { Valid: false }) return "请按两个修饰键，再按字母、数字或空格。";
        if (current == next) return save() ? null : "快捷键未保存。";
        int pending = id == 1 ? 2 : 1;
        if (next is { } key && !RegisterHotKey(window, pending, key.Modifiers | NoRepeat, key.VirtualKey))
            return Marshal.GetLastPInvokeError() == 1409 ? "这个快捷键已被占用，请换一个。" : "这个组合暂不可用，请换一个。";
        try
        {
            if (!save()) return "快捷键未保存。";
            Dispose();
            id = pending;
            current = next;
            return null;
        }
        finally
        {
            if (next.HasValue && id != pending) UnregisterHotKey(window, pending);
        }
    }

    public void Dispose()
    {
        if (current.HasValue) UnregisterHotKey(window, id);
        current = null;
    }

    [DllImport("user32.dll", SetLastError = true)]
    private static extern bool RegisterHotKey(nint window, int id, int modifiers, int key);
    [DllImport("user32.dll")]
    private static extern bool UnregisterHotKey(nint window, int id);
}
