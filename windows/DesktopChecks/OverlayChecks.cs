using System;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Threading;
using NotchBase.Core;
using PointPx = System.Drawing.Point;
using RectPx = System.Drawing.Rectangle;
using static NotchBase.Desktop.Program;

namespace NotchBase.Desktop;

internal static class OverlayChecks
{
    public static void DisplayCoordinates()
    {
        var primary = new Display("primary-id", new RectPx(0, 0, 1920, 1080), new RectPx(0, 0, 1920, 1040), 1, true);
        var left = new Display("left", new RectPx(-2560, -280, 2560, 1440), new RectPx(-2560, -220, 2560, 1380), 1.5, false);
        var cursor = new PointPx(-1280, -219);
        Require(Display.Select([primary, left], "pointer", cursor) == left, "follow pointer on negative origin");
        Require(Display.Select([primary, left], "left", new PointPx(1, 0)) == left, "pinned monitor");
        Require(Display.Select([primary], "left", cursor) == primary, "disconnected monitor fallback");
        Require(left.Center == cursor.X && left.Height == 920 && left.Near(cursor, 168, 5), "scaled working area");
        Require(!left.Near(new PointPx(-1280, -221), 168, 5), "taskbar above work area");
        Require(left.Near(new PointPx(-1154, -213), 168, 5) && !left.Near(new PointPx(-1153, -213), 168, 5),
            "scaled hover edge");
    }

    public static void EditorOverPreview(DesktopHost host)
    {
        host.TogglePreview(0);
        Pump();
        Require(host.Panel.IsVisible && host.Panel.Session.Pinned, "preview pinned");
        bool visibleEditor = false, hiddenPanel = false, heldDuringRefresh = false;
        Application.Current.Dispatcher.BeginInvoke(DispatcherPriority.ApplicationIdle, () =>
        {
            var editor = Application.Current.Windows.OfType<ModulePreferences>().FirstOrDefault();
            if (editor == null) return;
            try
            {
                visibleEditor = editor.IsVisible;
                hiddenPanel = host.Busy && !host.Panel.IsVisible && !host.Panel.SamplingActive;
                host.Panel.Refresh();
                heldDuringRefresh = !host.Panel.IsVisible;
            }
            finally { editor.Close(); }
        });
        host.Configure(Workspace.Monitor);
        Pump();
        Require(visibleEditor && hiddenPanel && heldDuringRefresh, "topmost overlay stays behind the editor");
        Require(host.Panel.IsVisible && host.Panel.SamplingActive && host.PreviewPage == 0 && !host.Busy,
            "close editor restores preview and sampling");
        host.EndPreview();
        Pump();
    }

    public static void OpenVisibleTimer(DesktopHost host)
    {
        Button? FindButton(DependencyObject root)
        {
            if (root is Button button) return button;
            for (int i = 0; i < VisualTreeHelper.GetChildrenCount(root); i++)
                if (FindButton(VisualTreeHelper.GetChild(root, i)) is { } child) return child;
            return null;
        }
        var open = FindButton(host.Panel.Surface) ?? throw new InvalidOperationException("No compact timer button");
        open.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
        Pump();
        Require(host.Panel.Session.Expanded && host.Panel.Session.Page == host.Workspace.Find(Workspace.Timer)!.Page,
            "selecting compact timer opens its own page");
        host.Panel.Collapse();
        Pump();
    }
}
