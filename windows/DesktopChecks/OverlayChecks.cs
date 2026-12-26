using System;
using System.Linq;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Threading;
using NotchBase.Core;
using NotchBase.FocusTimer;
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

    public static void Shortcuts(DesktopHost host, StateStore disk)
    {
        Require(!host.Options.PanelShortcut.HasValue && host.ChangeShortcut(new PanelShortcut(0, 'U')) != null,
            "a bare key cannot become a global shortcut");
        if (Environment.GetEnvironmentVariable("RUNNER_ENVIRONMENT") != "github-hosted") return;
        var first = new PanelShortcut(7, 'U');
        var next = new PanelShortcut(7, 'I');
        Require(host.ChangeShortcut(first) == null && disk.Load().PanelShortcut == first,
            "the chosen global shortcut survives restart");
        Require(RegisterHotKey(0, 99, next.Modifiers, next.VirtualKey), "second application occupies another key");
        try
        {
            Require(host.ChangeShortcut(next) != null && disk.Load().PanelShortcut == first &&
                !RegisterHotKey(0, 100, first.Modifiers, first.VirtualKey), "collision keeps the original binding active");
        }
        finally { UnregisterHotKey(0, 99); }
        Require(host.ChangeShortcut(next) == null && host.ChangeShortcut(null) == null && disk.Load().PanelShortcut == null,
            "rebind and clear persist");
        Require(RegisterHotKey(0, 100, first.Modifiers, first.VirtualKey) &&
            RegisterHotKey(0, 101, next.Modifiers, next.VirtualKey), "both keys are available to other apps");
        UnregisterHotKey(0, 100);
        UnregisterHotKey(0, 101);
    }

    [System.Runtime.InteropServices.DllImport("user32.dll")]
    private static extern bool RegisterHotKey(nint hwnd, int id, int modifiers, int key);
    [System.Runtime.InteropServices.DllImport("user32.dll")]
    private static extern bool UnregisterHotKey(nint hwnd, int id);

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
                hiddenPanel = host.Busy && !host.Panel.IsVisible && !Sampling(host);
                host.Panel.Refresh();
                heldDuringRefresh = !host.Panel.IsVisible;
            }
            finally { editor.Close(); }
        });
        host.Configure(Workspace.Monitor);
        Pump();
        Require(visibleEditor && hiddenPanel && heldDuringRefresh, "topmost overlay stays behind the editor");
        Require(host.Panel.IsVisible && Sampling(host) && host.PreviewPage == 0 && !host.Busy,
            "close editor restores preview and sampling");
        host.EndPreview();
        Pump();
    }

    public static void IslandModules(DesktopHost host, Action<FrameworkElement, string> snapshot)
    {
        var panel = host.Panel;
        var surface = panel.Surface;
        var single = surface.RenderSize;
        static int Percentages(DependencyObject view)
        {
            if (view is TextBlock label) return label.Text.EndsWith('%') ? 1 : 0;
            int count = 0;
            for (int i = 0; i < VisualTreeHelper.GetChildrenCount(view); i++)
                count += Percentages(VisualTreeHelper.GetChild(view, i));
            return count;
        }
        var clock = host.Workspace.Cards.Single(c => c.Value.Id == "dev.notchbase.worldclock").Key;
        void Pick(params string[] ids)
        {
            host.Options.IslandModules = ids;
            panel.Refresh();
            Pump();
        }
        void Visit(string name, int page)
        {
            var button = FindButton(surface, name) ?? throw new InvalidOperationException(name);
            button.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
            Pump();
            Require(panel.Session.Expanded && panel.Session.Page == page && surface.Opacity == 1 &&
                surface.Background is SolidColorBrush { Color: var color } && color == Colors.Black,
                name + " opens its assigned page on an opaque black panel");
            panel.Collapse();
            Pump();
        }

        Require(surface.Background is SolidColorBrush { Color: var fill } && fill == Colors.Black,
            "compact background remains black regardless of the desktop theme");
        Pick(Workspace.Monitor);
        Require(Sampling(host) && !Ticking(host) && surface.RenderSize == single,
            "fixed metrics resist automatic timer takeover");
        Pick(Workspace.Monitor, Workspace.Timer);
        var left = FindButton(surface, "查看CPU 与内存")!;
        var right = FindButton(surface, "查看专注计时")!;
        Require(left != null && right != null && Sampling(host) && Ticking(host) &&
                left.TranslatePoint(new Point(left.ActualWidth, 0), surface).X <= right.TranslatePoint(new Point(), surface).X + .1 &&
                surface.ActualWidth > single.Width && surface.ActualHeight == single.Height,
            "two compact modules have separate buttons and share one row");
        PumpFor(850);
        Require(Percentages(left!) == 2, "changing from one to two items keeps the CPU warm-up sample");
        snapshot(surface, "compact-dual.png");
        Visit("查看CPU 与内存", 0);
        Visit("查看专注计时", 1);
        Pick(Workspace.Links, clock);
        Require(!Sampling(host) && Ticking(host), "shared clock keeps minute updates without CPU sampling");
        snapshot(surface, "compact-clock.png");
        Visit("查看世界时钟", 2);
        Visit("查看常用入口", 1);
        Pick(Workspace.Links);
        Require(!Sampling(host) && !Ticking(host) && surface.RenderSize == single, "shortcut compact view has no polling");
        host.Workspace.SetEnabled(Workspace.Links, false);
        panel.Refresh();
        Pump();
        Require(FindButton(surface, "展开 NotchBase") != null && !Sampling(host) && !Ticking(host),
            "an unavailable fixed module uses the brand without background work");
        var previous = (host.Options.RememberPage, host.Options.LastPage);
        host.Options.RememberPage = true;
        host.Options.LastPage = 1;
        Visit("展开 NotchBase", 1);
        (host.Options.RememberPage, host.Options.LastPage) = previous;
        host.Workspace.SetEnabled(Workspace.Links, true);
        panel.Refresh();
        Pump();
        Require(FindButton(surface, "查看常用入口") != null, "enabling restores the fixed module");
        Pick();
        Require(Ticking(host) && !Sampling(host) && surface.RenderSize == single, "automatic timer restored");
        Console.WriteLine("PASS single, paired, shared, unavailable and automatic island content");
    }

    public static void OpenVisibleTimer(DesktopHost host)
    {
        var open = FindButton(host.Panel.Surface, "查看专注计时") ?? throw new InvalidOperationException("No compact timer button");
        open.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
        Pump();
        Require(host.Panel.Session.Expanded && host.Panel.Session.Page == host.Workspace.Find(Workspace.Timer)!.Page,
            "selecting compact timer opens its own page");
        ScrollLiveCards(host);
        host.Panel.Collapse();
        Pump();
    }

    private static void ScrollLiveCards(DesktopHost host)
    {
        var model = host.Workspace;
        model.Assign(Workspace.Timer, 0);
        for (int i = 0; i < 5; ++i)
        {
            var card = new SharedCard(1, $"example.notes{i}", "笔记", "Example", 1,
                Enumerable.Repeat(new CardItem("copy", "项目", "静态内容"), 6).ToArray());
            model.Install(model.Preview(card));
        }
        model.Assign(model.Cards.Single(c => c.Value.Id == "dev.notchbase.worldclock").Key, 0);
        var panel = host.Panel;
        panel.Open(0);
        Pump();
        var viewport = SettingsChecks.Find<ScrollViewer>(panel.Surface).First();
        Require(viewport.ScrollableHeight > 0 && Sampling(host) && Ticking(host),
            "visible CPU and running timer start updates without native extensions");
        viewport.ScrollToVerticalOffset(viewport.ScrollableHeight / 2);
        Pump();
        Require(!Sampling(host) && !Ticking(host) && Focus(host).Clock.Status == TimerStatus.Running,
            "scrolling to static cards suspends sampling and clock redraws without stopping the countdown");
        viewport.ScrollToEnd();
        Pump();
        Require(!Sampling(host) && Ticking(host), "shared clock starts when scrolled into view");
        viewport.ScrollToTop();
        Pump();
        Require(Sampling(host) && Ticking(host), "scrolling back resumes CPU and timer updates");
    }

    internal static Button? FindButton(DependencyObject root, string name)
    {
        if (root is Button button && AutomationProperties.GetName(button) == name) return button;
        for (int i = 0; i < VisualTreeHelper.GetChildrenCount(root); i++)
            if (FindButton(VisualTreeHelper.GetChild(root, i), name) is { } child) return child;
        return null;
    }

    public static void CollapseAndReopen(DesktopHost host)
    {
        var panel = host.Panel;
        var surface = panel.Surface;
        var layer = (Panel)surface.Child;
        var options = host.Options;
        // The two pages have different heights. A returning pointer can interrupt either close.
        panel.Open(0);
        Pump();
        options.ReduceMotion = false;
        var expanded = surface.RenderSize;
        panel.Collapse();
        Require(surface.Clip is RectangleGeometry { HasAnimatedProperties: true } && !surface.IsHitTestVisible &&
                !Sampling(host) && !Ticking(host), "hide clips the existing view and stops work immediately");
        Require(surface.RenderSize == expanded && !DependencyPropertyHelper.GetValueSource(surface, FrameworkElement.WidthProperty).IsAnimated &&
                !DependencyPropertyHelper.GetValueSource(surface, FrameworkElement.HeightProperty).IsAnimated,
            "close does not resize the layout every frame");
        panel.Open(1);
        PumpFor(450);
        Require(panel.IsVisible && surface.IsHitTestVisible && surface.Clip == null && surface.Opacity == 1 &&
                FindButton(surface, "开始") != null, "a cancelled close cannot remove the new page");

        panel.Collapse();
        CheckClosingFrames(surface, "hide");
        Require(!panel.IsVisible && layer.Children.Count == 0 && surface.Opacity == 0 && surface.Clip == null,
            "hide finishes transparent with no retained page");

        options.Island = true;
        options.IslandOpacity = 35;
        options.ReduceMotion = true;
        panel.Refresh();
        Pump();
        var compact = surface.RenderSize;
        Require(surface.Opacity == .35 && compact.Height < expanded.Height, "island opacity on first display");
        options.IslandOpacity = 65;
        var content = layer.Children[0];
        panel.PreviewIslandOpacity();
        Require(surface.Opacity == .65 && ReferenceEquals(content, layer.Children[0]), "live opacity keeps content");
        panel.Open(1);
        Pump();
        options.IslandOpacity = 40;
        panel.PreviewIslandOpacity();
        Require(surface.Opacity == 1, "expanded panel ignores island opacity");
        options.ReduceMotion = false;
        panel.Collapse();
        Require(surface.Clip is RectangleGeometry { HasAnimatedProperties: true }, "return to island uses the same curve");
        var hwnd = new System.Windows.Interop.WindowInteropHelper(panel).Handle;
        Require(Native.WindowReady(hwnd, passThrough: true), "docking releases the pointer before the animation ends");
        options.IslandOpacity = 25;
        panel.PreviewIslandOpacity();
        CheckClosingFrames(surface, "dock");
        Require(panel.IsVisible && surface.RenderSize == compact && layer.Children.Count == 1 &&
                surface.IsHitTestVisible && surface.Clip == null && surface.Opacity == .25,
            "dock uses current opacity and releases old views");
        panel.Open(1);
        PumpFor(330);
        panel.Collapse();
        panel.Open(0);
        PumpFor(450);
        Require(panel.Session.Expanded && surface.Opacity == 1 && surface.Clip == null &&
                Sampling(host) && layer.Children.Count == 1, "interrupting a dock keeps the new page");
        Require(Native.WindowReady(hwnd, passThrough: false), "reopening restores interaction immediately");
        options.ReduceMotion = true;
        panel.Collapse();
        Pump();
        Require(surface.Clip == null && surface.Opacity == .25 && surface.RenderSize == compact,
            "reduced motion docks immediately");
        panel.Open(1);
        Pump();
        options.ReduceMotion = false;
        panel.Collapse();
        options.Island = false;
        panel.Refresh();
        PumpFor(400);
        Require(!panel.IsVisible && surface.Opacity == 0 && layer.Children.Count == 0 &&
                !Sampling(host), "disabling the island mid-close wins over the pending dock");
        options.ReduceMotion = true;
        options.IslandOpacity = 70;
        Console.WriteLine("PASS animated close, interrupted dock, live compact opacity and reduced motion");
    }

    private static void CheckClosingFrames(Border surface, string name)
    {
        var initial = surface.RenderSize;
        double height = initial.Height, width = initial.Width;
        bool centered = true, shrinking = true, stableLayout = true;
        int steps = 0;
        void Sample(object? sender, EventArgs args)
        {
            if (surface.Clip is not RectangleGeometry mask) return;
            var frame = mask.Rect;
            centered &= Math.Abs(frame.Left * 2 + frame.Width - initial.Width) < .01 && frame.Top <= 0;
            shrinking &= frame.Width <= width + .01 && frame.Bottom <= height + .01;
            stableLayout &= surface.RenderSize == initial;
            if (frame.Bottom < height - .01 && frame.Bottom > 32) steps++;
            (width, height) = (frame.Width, frame.Bottom);
        }

        CompositionTarget.Rendering += Sample;
        try { PumpFor(450); }
        finally { CompositionTarget.Rendering -= Sample; }
        Console.WriteLine($"CLOSE {name}: {steps} intermediate sizes, centered={centered}, monotone={shrinking}, stable layout={stableLayout}");
        Require(steps > 0 && centered && shrinking && stableLayout, name + " shrinks from the top center without layout jumps");
    }

    public static void PageFooters(DesktopHost host)
    {
        var panel = host.Panel;
        var options = host.Options;
        Require(host.ChangeModule(Workspace.Links, false), "pause shortcuts for fixture setup");
        options.ExtensionLists[Workspace.Links] = new()
        {
            ["Shortcuts"] = Enumerable.Range(1, 11).Select(n => @$"C:\项目\入口 {n}").ToArray()
        };
        Require(host.ChangeModule(Workspace.Links, true), "activate the saved shortcuts");
        panel.Open(1);
        foreach (bool folders in new[] { false, true })
        foreach (int per in Enumerable.Range(1, 10))
        {
            options.ExtensionData[Workspace.Links] = new()
            {
                ["ShortcutFolders"] = folders.ToString(), ["ShortcutCount"] = per.ToString()
            };
            host.Extensions.SettingsChanged(Workspace.Links);
            panel.Refresh();
            Pump();
            var first = Measure();
            Press("上一页");
            var last = Measure();
            Press("下一页");
            var back = Measure();
            Require(first == last && first == back, $"stable footer at 125% and 150% (folders={folders}, per={per})");
        }
        Require(host.ChangeModule(Workspace.Links, false), "pause shortcuts after measuring");
        options.ExtensionLists.Remove(Workspace.Links);
        options.ExtensionData.Remove(Workspace.Links);
        Require(host.ChangeModule(Workspace.Links, true), "return to empty shortcuts");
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
