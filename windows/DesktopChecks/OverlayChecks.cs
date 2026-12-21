using System;
using System.Linq;
using System.Windows;
using System.Windows.Automation;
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
        var open = FindButton(host.Panel.Surface, "查看专注计时") ?? throw new InvalidOperationException("No compact timer button");
        open.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
        Pump();
        Require(host.Panel.Session.Expanded && host.Panel.Session.Page == host.Workspace.Find(Workspace.Timer)!.Page,
            "selecting compact timer opens its own page");
        host.Panel.Collapse();
        Pump();
    }

    private static Button? FindButton(DependencyObject root, string name)
    {
        if (root is Button button && AutomationProperties.GetName(button) == name) return button;
        for (int i = 0; i < VisualTreeHelper.GetChildrenCount(root); i++)
            if (FindButton(VisualTreeHelper.GetChild(root, i), name) is { } child) return child;
        return null;
    }

    public static void DismissTransfer(DesktopHost host)
    {
        var panel = host.Panel;
        bool cleared = false;
        void VisibilityChanged(object _, DependencyPropertyChangedEventArgs args)
        {
            if (!panel.IsVisible)
                cleared = ((Panel)panel.Surface.Child).Children.Count == 0 &&
                    !panel.Surface.IsHitTestVisible && panel.Surface.Opacity == 0;
        }
        panel.IsVisibleChanged += VisibilityChanged;
        panel.Disarm();
        Pump();
        panel.IsVisibleChanged -= VisibilityChanged;
        Require(cleared && !panel.IsVisible, "drop prompt is cleared before the reusable window is hidden");
        panel.PreviewTransfer(Workspace.Files);
        panel.Disarm();
        panel.Open(1);
        Pump();
        Require(panel.IsVisible && panel.Surface.IsHitTestVisible && FindButton(panel.Surface, "开始") != null,
            "a pending dismissal cannot hide the new timer page");
        panel.Collapse();
        Pump();
    }

    public static void PageFooters(DesktopHost host)
    {
        var panel = host.Panel;
        var options = host.Options;
        options.Shortcuts = Enumerable.Range(1, 11).Select(n => @$"C:\项目\入口 {n}").ToList();
        panel.Open(1);
        foreach (bool folders in new[] { false, true })
        foreach (int per in Enumerable.Range(1, 10))
        {
            options.ShortcutFolders = folders;
            options.ShortcutCount = per;
            panel.ResetList(Workspace.Links);
            Pump();
            var first = Measure();
            Press("上一页");
            var last = Measure();
            Press("下一页");
            var back = Measure();
            Require(first == last && first == back, $"stable footer at 125% and 150% (folders={folders}, per={per})");
        }
        options.Shortcuts.Clear();
        options.ShortcutCount = 3;
        options.ShortcutFolders = true;
        panel.Collapse();
        Pump();

        void Press(string label)
        {
            var button = FindButton(panel.Surface, label) ?? throw new InvalidOperationException(label);
            button.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
            Pump();
        }

        // Measure the actual page on detached DPI roots without touching the system display.
        (double, double) Measure()
        {
            var page = (FrameworkElement)panel.Surface.Child;
            panel.Surface.Child = null;
            var canvas = new Grid { UseLayoutRounding = true };
            canvas.Children.Add(page);
            try { return (Top(1.25), Top(1.5)); }
            finally
            {
                canvas.Children.Clear();
                panel.Surface.Child = page;
            }

            double Top(double scale)
            {
                VisualTreeHelper.SetRootDpi(canvas, new DpiScale(scale, scale));
                canvas.Measure(new Size(412, 820));
                canvas.Arrange(new Rect(canvas.DesiredSize));
                canvas.UpdateLayout();
                var button = FindButton(page, "下一页") ?? throw new InvalidOperationException("No pager");
                double top = button.TranslatePoint(new Point(), canvas).Y;
                Require(top > 100, "pager has a layout position");
                return Math.Round(top * scale);
            }
        }
    }
}
