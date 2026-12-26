using System;
using System.Windows;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using NotchBase.Core;
using PointPx = System.Drawing.Point;
using RectPx = System.Drawing.Rectangle;

namespace NotchBase.Desktop;

/// Only opt-in clicks own pixels. Dwell uses the regular 85 ms pointer sample
/// and never creates a window over another application's tabs.
internal sealed class EdgeStrip : Window
{
    private readonly nint handle;
    private RectPx zone;
    private (PointPx Point, int Timestamp, Action Open)? pressed;

    internal EdgeStrip(Func<Action> beginClick)
    {
        Title = "NotchBase 顶边";
        WindowStyle = WindowStyle.None;
        ResizeMode = ResizeMode.NoResize;
        AllowsTransparency = true;
        // A fully transparent pixel in a layered window would pass the click on.
        Background = new SolidColorBrush(Color.FromArgb(1, 0, 0, 0));
        ShowActivated = ShowInTaskbar = Focusable = false;
        Topmost = true;
        Width = 120;
        Height = 3;
        handle = new WindowInteropHelper(this).EnsureHandle();
        MouseLeftButtonDown += (_, e) =>
        {
            if (Native.Cursor(out var point) && zone.Contains(point) && CaptureMouse())
                pressed = (point, e.Timestamp, beginClick());
            e.Handled = true;
        };
        LostMouseCapture += (_, _) => pressed = null;
        MouseMove += (_, _) =>
        {
            if (pressed is { } start && (!Native.Cursor(out var point) || !zone.Contains(point) ||
                Math.Abs(start.Point.X - point.X) >= SystemParameters.MinimumHorizontalDragDistance * VisualTreeHelper.GetDpi(this).DpiScaleX))
                pressed = null;
        };
        MouseLeftButtonUp += (_, e) =>
        {
            var open = pressed is { } start &&
                unchecked((uint)(e.Timestamp - start.Timestamp)) <= System.Windows.Forms.SystemInformation.DoubleClickTime &&
                Native.Cursor(out var point) && zone.Contains(point) ? start.Open : null;
            ReleaseMouseCapture();
            e.Handled = true;
            open?.Invoke();
        };
    }

    internal bool Place(Display screen)
    {
        zone = EdgePolicy.TopEdge(screen.Work, screen.Scale);
        if (!Native.PrepareWindow(handle, passThrough: false)) return false;
        if (!IsVisible)
        {
            if (!Native.PositionEdge(handle, zone)) return false;
            Show();
        }
        return Native.WindowReady(handle, passThrough: false) && Native.PositionEdge(handle, zone);
    }
}
