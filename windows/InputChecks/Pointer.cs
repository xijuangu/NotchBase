using System;
using System.ComponentModel;
using System.Diagnostics;
using System.Drawing;
using System.Runtime.InteropServices;
using System.Threading;
using System.Windows.Forms;

namespace NotchBase.InputChecks;

internal sealed class Pointer : IDisposable
{
    private readonly Point initial;
    private readonly Rectangle desktop;
    private bool pressed;
    public Point Top { get; }

    private Pointer(Point position, Rectangle workArea)
    {
        initial = position;
        desktop = SystemInformation.VirtualScreen;
        Top = new Point(workArea.Left + workArea.Width / 2, workArea.Top);
    }

    public static bool TryOpen(out Pointer? result, out string reason)
    {
        result = null;
        reason = "The runner has no interactive logon session.";
        if (!Environment.UserInteractive || Process.GetCurrentProcess().SessionId == 0) return false;
        SetProcessDpiAwarenessContext(-4);
        var handle = OpenInputDesktop(0, false, 1); // DESKTOP_READOBJECTS
        if (handle == 0)
        {
            reason = $"OpenInputDesktop unavailable (Win32 {Marshal.GetLastWin32Error()}).";
            return false;
        }
        CloseDesktop(handle);
        if (Screen.PrimaryScreen is not { } primary || !GetCursorPos(out var original))
        {
            reason = "No primary screen or readable cursor.";
            return false;
        }

        var work = primary.WorkingArea;
        var mouse = new Pointer(original, work);
        Console.WriteLine($"Windows {Environment.OSVersion.Version} · work area {work}");
        var target = new Point(work.Left + work.Width / 4, work.Top + work.Height / 2);
        if (target == original) target.X += 12;
        try
        {
            mouse.Move(target);
            if (SpinWait.SpinUntil(() => GetCursorPos(out var current) && current == target, 1500))
            {
                result = mouse;
                return true;
            }
            reason = "The runner did not deliver pointer movement to its desktop.";
        }
        catch (Win32Exception e) { reason = "Desktop input unavailable: " + e.Message; }
        mouse.Dispose();
        return false;
    }

    public void Move(Point location)
    {
        // Absolute mouse input uses a normalized [0, 65535] range across the virtual screen.
        int x = (int)((location.X - desktop.Left + .5) * 65536 / desktop.Width);
        int y = (int)((location.Y - desktop.Top + .5) * 65536 / desktop.Height);
        Send(0x8000 | 0x4000 | 0x0001, x, y); // ABSOLUTE | VIRTUALDESK | MOVE
    }

    public void Slide(Point from, Point to)
    {
        const int steps = 24;
        for (int i = 1; i <= steps; ++i)
        {
            Move(new Point(from.X + (to.X - from.X) * i / steps, from.Y + (to.Y - from.Y) * i / steps));
            Thread.Sleep(20);
        }
    }

    public void Press(Point point, int settleMilliseconds = 100)
    {
        Move(point);
        Thread.Sleep(settleMilliseconds);
        if (!GetCursorPos(out var current) || current != point)
            throw new InvalidOperationException($"Expected pointer at {point}, got {current}.");
        Send(0x0002);
        pressed = true;
    }

    public void Click(Point point)
    {
        Press(point);
        try { Thread.Sleep(35); }
        finally { Release(); }
    }

    public void WheelDown(Point point)
    {
        Move(point);
        Thread.Sleep(150);
        Send(0x800, data: unchecked((uint)-120));
    }

    public void RightClick(Point point)
    {
        Move(point);
        Thread.Sleep(50);
        Send(0x0008);
        try { Thread.Sleep(35); }
        finally { Send(0x0010); }
    }

    public void Release()
    {
        if (pressed) Send(0x0004);
        pressed = false;
    }

    public void Dispose()
    {
        Release();
        SetCursorPos(initial.X, initial.Y);
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct MouseInput
    {
        public int X, Y;
        public uint Data, Flags, Time;
        public nuint ExtraInfo;
    }
    [StructLayout(LayoutKind.Sequential)]
    private struct KeyboardInput
    {
        public ushort Key, Scan;
        public uint Flags, Time;
        public nuint Extra;
    }
    [StructLayout(LayoutKind.Explicit)]
    private struct Payload
    {
        [FieldOffset(0)] public MouseInput Mouse;
        [FieldOffset(0)] public KeyboardInput Key;
    }
    [StructLayout(LayoutKind.Sequential)]
    private struct Input
    {
        public uint Type;
        public Payload Event;
    }

    private static void SendKey(ushort key, bool up = false)
    {
        var input = new Input { Type = 1, Event = new() { Key = new() { Key = key, Flags = up ? 2u : 0 } } };
        if (SendInput(1, ref input, Marshal.SizeOf<Input>()) != 1)
            throw new Win32Exception(Marshal.GetLastWin32Error());
    }

    public static void TapShift()
    {
        SendKey(0x10);
        SendKey(0x10, true);
    }

    public static void AltTab()
    {
        try
        {
            SendKey(0x12); // Alt
            SendKey(0x09); // Tab
        }
        finally { SendKey(0x09, true); SendKey(0x12, true); }
    }

    public static void Shortcut(ushort key, bool repeat = false)
    {
        try
        {
            SendKey(0x11); // Control
            SendKey(0x10); // Shift
            SendKey(key);
            if (repeat) { Thread.Sleep(300); SendKey(key); }
        }
        finally { SendKey(key, true); SendKey(0x10, true); SendKey(0x11, true); }
    }

    private static void Send(uint flags, int x = 0, int y = 0, uint data = 0)
    {
        var input = new Input { Event = new() { Mouse = new() { X = x, Y = y, Flags = flags, Data = data } } };
        if (SendInput(1, ref input, Marshal.SizeOf<Input>()) != 1)
            throw new Win32Exception(Marshal.GetLastWin32Error());
    }

    [DllImport("user32.dll", SetLastError = true)] private static extern uint SendInput(uint n, ref Input input, int size);
    [DllImport("user32.dll")] private static extern bool GetCursorPos(out Point point);
    [DllImport("user32.dll")] private static extern bool SetCursorPos(int x, int y);
    [DllImport("user32.dll")] private static extern bool SetProcessDpiAwarenessContext(nint context);
    [DllImport("user32.dll", SetLastError = true)] private static extern nint OpenInputDesktop(uint flags, bool inherit, uint access);
    [DllImport("user32.dll")] private static extern bool CloseDesktop(nint desktopHandle);
}
