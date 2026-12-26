using System;
using System.Collections.Generic;
using System.Linq;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Interop;
using Screen = System.Windows.Forms.Screen;
using PointPx = System.Drawing.Point;
using RectPx = System.Drawing.Rectangle;

namespace NotchBase.Desktop;

internal sealed record Display(string Id, RectPx Bounds, RectPx Work, double Scale, bool Primary)
{
    public double Width => Work.Width / Scale;
    public double Height => Work.Height / Scale;
    public int Center => Work.Left + Work.Width / 2;

    public bool Near(PointPx point, double width, double height) =>
        point.Y >= Work.Top && point.Y < Work.Top + Math.Ceiling(height * Scale) &&
        Math.Abs(point.X - Center) <= width * Scale / 2;

    public static Display[] All()
    {
        return Screen.AllScreens.Select(s =>
        {
            var r = s.Bounds;
            nint monitor = Native.MonitorFromPoint(new PointPx(r.Left + 1, r.Top + 1), 2);
            var dpi = Native.GetDpiForMonitor(monitor, 0, out var hor, out _) == 0 ? hor : 96;
            return new Display(s.DeviceName, r, s.WorkingArea, Math.Max(1, dpi / 96d), s.Primary);
        }).ToArray();
    }

    public static Display Select(Display[] list, string preferred, PointPx cursor)
    {
        var selected = preferred == "pointer" ? list.FirstOrDefault(s => s.Bounds.Contains(cursor)) :
            list.FirstOrDefault(s => s.Id == preferred);
        return selected ?? list.FirstOrDefault(s => s.Primary) ?? list[0];
    }
}

internal static class Native
{
    internal const int WmMouseActivate = 0x21, WmMouseHWheel = 0x20e;
    internal const int WmPowerBroadcast = 0x218;
    private static readonly Guid SessionDisplayStatus = new("2B84C20E-AD23-4DDF-93DB-05FFBD7EFCA5");
    private const int ExStyle = -20, ToolWindow = 0x80, NoActivate = 0x08000000;
    private const int Transparent = 0x20, Layered = 0x80000;
    private const int FrameChanged = 0x20, NoMove = 2, NoSize = 1, NoZOrder = 4, KeepFocus = 0x10;
    internal static long Now => Environment.TickCount64;
    internal static nint WatchSessionDisplay(nint handle) =>
        RegisterPowerSettingNotification(handle, in SessionDisplayStatus, 0);

    internal static int? SessionDisplayState(nint change, nint data)
    {
        const int powerSettingChange = 0x8013;
        if (change != powerSettingChange || data == 0) return null;
        var setting = Marshal.PtrToStructure<PowerSetting>(data);
        if (setting.Id != SessionDisplayStatus || setting.Length != sizeof(int)) return null;
        return Marshal.ReadInt32(data, Marshal.SizeOf<PowerSetting>());
    }

    // POWERBROADCAST_SETTING has a variable-length payload after this header.
    [StructLayout(LayoutKind.Sequential)]
    private struct PowerSetting
    {
        public Guid Id;
        public uint Length;
    }

    // A queued suspend callback can itself be delivered after resume. Use
    // awake time for reading, independently of a timer's absolute deadline.
    internal static long NoticeTime() => QueryUnbiasedInterruptTime(out ulong ticks) ? (long)(ticks / 10_000) : Now;
    internal static bool Cursor(out PointPx point) => GetCursorPos(out point);
    // The high bit is authoritative. The low bit is only an extra hint for
    // short clicks between observations. No assumption about swapped buttons.
    internal static (bool Held, bool Recent) MouseButtons()
    {
        int buttons = GetAsyncKeyState(1) | GetAsyncKeyState(2) | GetAsyncKeyState(4) |
                      GetAsyncKeyState(5) | GetAsyncKeyState(6);
        return ((buttons & 0x8000) != 0, (buttons & 1) != 0);
    }

    internal static bool ForegroundIsInteracting()
    {
        var info = new GuiInfo { Size = (uint)Marshal.SizeOf<GuiInfo>() };
        return GetGUIThreadInfo(0, ref info) && (info.Capture != 0 || (info.Flags & (2u | 4u | 8u | 16u)) != 0);
    }

    internal static bool FullScreen(Display screen, nint ownHandle)
    {
        nint front = GetForegroundWindow();
        if (front == 0 || front == ownHandle || front == GetShellWindow() || IsZoomed(front) ||
            !GetWindowRect(front, out var r)) return false;
        var s = screen.Bounds;
        if (r.Left > s.Left || r.Top > s.Top || r.Right < s.Right || r.Bottom < s.Bottom) return false;
        var name = new System.Text.StringBuilder(96);
        GetClassName(front, name, name.Capacity);
        return name.ToString() is not ("Progman" or "WorkerW" or "Shell_TrayWnd" or "Shell_SecondaryTrayWnd");
    }

    // A WPF per-pixel window needs WS_EX_TRANSPARENT for cross-process
    // hit testing. Preserve WPF's flags, including WS_EX_LAYERED.
    internal static bool PrepareWindow(nint handle, bool passThrough)
    {
        nint style = GetWindowLongPtr(handle, ExStyle);
        if (style == 0 && Marshal.GetLastPInvokeError() != 0) return false;
        nint next = style | ToolWindow | NoActivate;
        next = passThrough ? next | Transparent : next & ~(nint)Transparent;
        if (style == next) return true;
        // SetLastError=true clears last error before the P/Invoke on .NET 10.
        if (SetWindowLongPtr(handle, ExStyle, next) == 0 && Marshal.GetLastPInvokeError() != 0) return false;
        return SetWindowPos(handle, 0, 0, 0, 0, 0, FrameChanged | NoMove | NoSize | NoZOrder | KeepFocus);
    }

    internal static bool WindowReady(nint handle, bool passThrough)
    {
        const int mask = Layered | Transparent | ToolWindow | NoActivate;
        nint expected = Layered | ToolWindow | NoActivate | (passThrough ? Transparent : 0);
        return (GetWindowLongPtr(handle, ExStyle) & mask) == expected;
    }

    internal static RectPx? Bounds(Window window) =>
        GetWindowRect(new WindowInteropHelper(window).Handle, out var rect)
            ? RectPx.FromLTRB(rect.Left, rect.Top, rect.Right, rect.Bottom) : null;

    internal static bool PositionEdge(nint handle, RectPx zone) =>
        SetWindowPos(handle, -1, zone.X, zone.Y, zone.Width, zone.Height, KeepFocus | 0x0200);

    internal static void Position(nint handle, Display display, double width, double height, int center)
    {
        int w = Math.Min(display.Work.Width, (int)Math.Ceiling(width * display.Scale));
        int h = Math.Min(display.Work.Height, (int)Math.Ceiling(height * display.Scale));
        SetWindowPos(handle, -1, center - w / 2, display.Work.Top, w, h, 0x0010 | 0x0200);
    }

    internal static bool IsInForeground(Window window) => GetForegroundWindow() == new WindowInteropHelper(window).Handle;
    [StructLayout(LayoutKind.Sequential)]
    private struct WindowRect
    {
        public int Left, Top, Right, Bottom;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct GuiInfo
    {
        public uint Size, Flags;
        public nint Active, Focus, Capture, MenuOwner, MoveSize, Caret;
        public WindowRect Rect;
    }

    [DllImport("kernel32.dll")] private static extern bool QueryUnbiasedInterruptTime(out ulong ticks);
    [DllImport("kernel32.dll")] private static extern ulong GetTickCount64();
    internal static long TimerTime() => (long)GetTickCount64();
    [DllImport("user32.dll")] internal static extern nint MonitorFromPoint(PointPx p, uint flags);
    [DllImport("user32.dll")] private static extern nint RegisterPowerSettingNotification(nint recipient, in Guid key, uint flags);
    [DllImport("user32.dll")] internal static extern bool UnregisterPowerSettingNotification(nint registration);
    [DllImport("shcore.dll")] internal static extern int GetDpiForMonitor(nint monitor, int type, out uint x, out uint y);
    [DllImport("user32.dll")] private static extern bool GetCursorPos(out PointPx point);
    [DllImport("user32.dll")] private static extern ushort GetAsyncKeyState(int key);
    [DllImport("user32.dll")] private static extern bool GetGUIThreadInfo(uint thread, ref GuiInfo info);
    [DllImport("user32.dll")] private static extern nint GetForegroundWindow();
    [DllImport("user32.dll")] private static extern nint GetShellWindow();
    [DllImport("user32.dll")] private static extern bool IsZoomed(nint handle);
    [DllImport("user32.dll")] private static extern bool GetWindowRect(nint handle, out WindowRect rect);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern int GetClassName(nint handle, System.Text.StringBuilder text, int max);
    [DllImport("user32.dll", EntryPoint = "GetWindowLongPtrW", SetLastError = true)] private static extern nint GetWindowLongPtr(nint h, int i);
    [DllImport("user32.dll", EntryPoint = "SetWindowLongPtrW", SetLastError = true)] private static extern nint SetWindowLongPtr(nint h, int i, nint value);
    [DllImport("user32.dll")]
    private static extern bool SetWindowPos(nint h, nint after, int x, int y, int w, int height, int flags);
}
