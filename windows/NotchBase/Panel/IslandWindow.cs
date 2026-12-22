using System;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Threading;
using Microsoft.Win32;
using NotchBase.Core;
using RectPx = System.Drawing.Rectangle;
using static NotchBase.Desktop.PanelUi;

namespace NotchBase.Desktop;

internal sealed partial class IslandWindow : Window, IDisposable
{
    private readonly DesktopHost host;
    private readonly bool testing;
    private readonly nint handle;
    private readonly HwndSource source;
    private readonly DispatcherTimer pointer = new(DispatcherPriority.Background);
    private readonly DispatcherTimer feedback = new(DispatcherPriority.Background) { Interval = TimeSpan.FromSeconds(1.5) };
    private readonly Grid root = new();
    private readonly Grid layer = new() { VerticalAlignment = VerticalAlignment.Top, ClipToBounds = true };
    private Display[] screens = Display.All();
    private Display current;
    private long? hoverAt;
    private long lastScroll, lastDisplayCheck;
    private bool waitForExit, disposed;
    private object? closing;
    private int menuCount;
    private bool wasExpanded;
    private TextBlock? brand;
    private string? message;
    private ScrollViewer? scroller;
    private int lastPage = -1;
    private const double HeaderHeight = 50;
    private double Wide => Math.Min(412, current.Width);
    private double MaxHeightDip => Math.Max(130, Math.Min(820, current.Height - 16));
    private bool Motion => !Options.ReduceMotion && (testing || SystemParameters.ClientAreaAnimation);
    private Preferences Options => host.Options;
    private Workspace Model => host.Workspace;
    private Countdown Clock => host.Timer;
    private double CompactOpacity => !Options.Hover && Surface.IsMouseOver ? 1 : Options.IslandOpacity / 100d;
    public PanelSession Session { get; }
    public Border Surface { get; } = new()
    {
        VerticalAlignment = VerticalAlignment.Top, HorizontalAlignment = HorizontalAlignment.Center,
        ClipToBounds = true, Background = Brushes.Black, RenderTransformOrigin = new Point(.5, 0)
    };
    public bool Interacting => menuCount > 0;
    public bool InFullScreen => Native.FullScreen(current, handle);
    internal bool CanRevealAutomatically => !disposed && !Interacting && !Session.Expanded && !Session.Pinned &&
        !Native.FullScreen(SelectedDisplay(), handle);

    public IslandWindow(DesktopHost owner, bool testing)
    {
        this.testing = testing;
        host = owner;
        Session = new PanelSession(Model);
        current = SelectedDisplay();
        Title = "NotchBase";
        WindowStyle = WindowStyle.None;
        ResizeMode = ResizeMode.NoResize;
        AllowsTransparency = true;
        Background = Brushes.Transparent;
        Topmost = true;
        ShowActivated = false;
        Focusable = false;
        ShowInTaskbar = false;
        UseLayoutRounding = true;
        SnapsToDevicePixels = true;
        FontFamily = TextFace;
        TextOptions.SetTextFormattingMode(this, TextFormattingMode.Display);
        Width = Wide;
        Height = MaxHeightDip;
        Content = root;
        root.Children.Add(Surface);
        Surface.Child = layer;
        Surface.PreviewMouseRightButtonUp += (_, e) => { e.Handled = true; host.OpenActions(); };
        Surface.PreviewMouseWheel += Wheel;
        Surface.MouseEnter += (_, _) => UpdateCompactOpacity(animate: true);
        Surface.MouseLeave += (_, _) => UpdateCompactOpacity(animate: true);
        handle = new WindowInteropHelper(this).EnsureHandle();
        Native.PrepareWindow(handle);
        source = HwndSource.FromHwnd(handle)!;
        source.AddHook(Messages);
        pointer.Tick += (_, _) => Observe();
        feedback.Tick += (_, _) => { feedback.Stop(); message = null; UpdateBrand(); };
        InitUpdates();
    }

    public void Start()
    {
        if (!testing) SystemEvents.DisplaySettingsChanged += ScreenChange;
        Refresh();
    }

    private void ScreenChange(object? sender, EventArgs e) => Dispatcher.InvokeAsync(DisplaysChanged);
    public void DisplaysChanged()
    {
        if (disposed) return;
        screens = Display.All();
        current = SelectedDisplay();
        Refresh();
    }

    private Display SelectedDisplay()
    {
        Native.Cursor(out var p);
        return Display.Select(screens, Options.Display, p);
    }

    private nint Messages(nint window, int messageId, nint w, nint l, ref bool handled)
    {
        if (messageId == Native.WmMouseActivate) { handled = true; return 3; } // MA_NOACTIVATE
        if (messageId == Native.WmMouseHWheel && Session.Expanded && !Interacting)
        {
            int delta = (short)((long)w >> 16);
            if (delta != 0) StepPage(Math.Sign(delta));
            handled = true;
        }
        return 0;
    }

    private void Wheel(object sender, MouseWheelEventArgs e)
    {
        if (!Session.Expanded || Interacting || e.Delta == 0 || Options.Pages <= 1) return;
        if (scroller?.ScrollableHeight > 0 && (Keyboard.Modifiers & ModifierKeys.Shift) == 0) return;
        e.Handled = true;
        StepPage(-Math.Sign(e.Delta));
    }

    private void StepPage(int direction)
    {
        if (Native.Now - lastScroll < 300 || Options.Pages <= 1) return;
        lastScroll = Native.Now;
        Navigate(direction);
    }

    public void Navigate(int delta)
    {
        Session.Navigate(delta, Native.Now);
        if (Options.RememberPage && Session.PreviewPage == null) host.Save();
        Refresh();
        if (Session.PreviewPage != null) host.PreviewChanged();
    }

    public void Open(int? page, int hold = 350)
    {
        if (disposed) return;
        if (!Session.Expanded) current = SelectedDisplay();
        waitForExit = false;
        hoverAt = null;
        Session.Open(page, Native.Now, hold);
        Refresh();
    }

    public void Reveal(string id, int hold = 3500)
    {
        if (disposed || Model.Find(id) is not { Active: true } entry) return;
        Open(entry.Page, hold);
        var viewport = scroller;
        if (viewport?.Content is not StackPanel stack) return;
        var card = stack.Children.OfType<FrameworkElement>().FirstOrDefault(view => Equals(view.Tag, id));
        if (card == null) return;
        Dispatcher.InvokeAsync(() =>
        {
            // Layout may have been replaced by a page turn or a collapse before this callback.
            if (viewport != scroller || !Session.Expanded || viewport.ScrollableHeight <= 0) return;
            double top = card.TranslatePoint(new Point(), stack).Y;
            if (top < viewport.VerticalOffset || top + card.ActualHeight > viewport.VerticalOffset + viewport.ViewportHeight)
                viewport.ScrollToVerticalOffset(top);
        }, DispatcherPriority.Loaded);
    }

    public void Collapse()
    {
        if (disposed) return;
        bool preview = Session.PreviewPage != null;
        Session.Collapse();
        WaitOutside();
        Refresh();
        if (preview) host.PreviewChanged();
    }

    private void WaitOutside()
    {
        waitForExit = true;
        hoverAt = null;
    }

    public void PreferencesChanged()
    {
        current = SelectedDisplay();
        Session.ProtectResize(Native.Now);
        Refresh();
    }

    public void PreviewIslandOpacity() => UpdateCompactOpacity(animate: false);

    private void UpdateCompactOpacity(bool animate)
    {
        if (disposed || !IsVisible || !Options.Island || Session.Expanded || closing != null) return;
        var from = Surface.Opacity;
        var target = CompactOpacity;
        if ((double)Surface.GetAnimationBaseValue(OpacityProperty) == target && animate) return;
        Surface.Opacity = target;
        Surface.BeginAnimation(OpacityProperty, animate && Motion && from != target ? Ease(from, target, 120) : null);
    }

    public void HoldMenu(ContextMenu menu)
    {
        ++menuCount;
        menu.Closed += (_, _) => { menuCount = Math.Max(0, menuCount - 1); Session.ProtectResize(Native.Now); };
    }

    private void Observe()
    {
        if (disposed || host.Busy || Interacting || !Native.Cursor(out var point)) return;
        long now = Native.Now;
        bool held = Native.LeftDown;
        var screen = Session.Expanded ? current : Display.Select(screens, Options.Display, point);
        if (Session.Expanded)
        {
            bool inside = screen.Near(point, Surface.ActualWidth + 5, Surface.ActualHeight + 3);
            if (Session.ShouldClose(inside, held || Native.OtherDown, now)) Collapse();
            return;
        }
        bool hot = screen.Near(point, Options.Island ? compactWidth + 2 : 168, Options.Island ? 34 : 5);
        if (!hot) { hoverAt = null; waitForExit = false; }
        if (hot && !held && !waitForExit) hoverAt ??= now;
        if (held) hoverAt = null;
        if (Options.Island && now - lastDisplayCheck >= 400)
        {
            lastDisplayCheck = now;
            bool full = Native.FullScreen(screen, handle);
            if (current != screen || IsVisible == full && closing == null)
            {
                current = screen;
                Refresh();
            }
        }
        if (!Options.Hover || !hot) return;
        bool moving = Native.IsMoving();
        if (held && moving) WaitOutside();
        var action = EdgePolicy.Decide(new(hot, held, moving, Native.OtherDown, Native.FullScreen(screen, handle),
            Options.Hover, hoverAt.HasValue && now - hoverAt >= Options.OpenDelay, waitForExit, IsMouseCaptureWithin));
        if (action == EdgeAction.Open) Open(null, 0);
    }

    public void Feedback(string text)
    {
        message = text;
        UpdateBrand();
        feedback.Stop();
        feedback.Start();
    }

    private void UpdateBrand()
    {
        if (brand == null) return;
        brand.Text = message ?? "NotchBase";
        brand.Foreground = message == null ? Ink : Accent;
    }

    private void IdleRate()
    {
        pointer.Interval = TimeSpan.FromMilliseconds(Session.Expanded ? 40 : 85);
        bool hidden = !Options.Island && !Options.Hover && !Session.Expanded;
        if (!testing && (hidden || Session.Pinned))
            pointer.Stop();
        else if (!testing && !pointer.IsEnabled) pointer.Start();
    }

    public void Refresh()
    {
        if (disposed) return;
        if (host.Busy)
        {
            pointer.Stop();
            BeginRender();
            closing = null;
            ClearView();
            EndRender();
            if (IsVisible) Hide();
            return;
        }
        IdleRate();
        var clip = (Surface.Clip as RectangleGeometry)?.Rect;
        double oldHeight = clip?.Bottom ?? Surface.ActualHeight;
        double oldWidth = clip?.Width ?? Surface.ActualWidth;
        double oldOpacity = Surface.Opacity;
        double scroll = Session.Page == lastPage && wasExpanded ? scroller?.VerticalOffset ?? 0 : 0;
        bool visible = IsVisible && (closing == null || clip != null && oldOpacity > 0);
        bool expanded = Session.Expanded;
        BeginRender();
        if (!expanded)
        {
            bool dock = Options.Island && !InFullScreen;
            if (visible && wasExpanded && Motion && layer.Children.Count == 1 && oldHeight > 31)
            {
                CollapseView(dock);
                EndRender();
                return;
            }
            if (!dock)
            {
                EndRender();
                // A settings change can turn off the island while it is docking.
                // Let an ordinary hide finish, but supersede a pending dock.
                if (IsVisible && (closing == null || Surface.IsHitTestVisible || !Motion))
                    ReleaseView(closing = new object());
                return;
            }
        }
        closing = null;
        Surface.Clip = null;
        Surface.IsHitTestVisible = true;
        Surface.BeginAnimation(OpacityProperty, null);
        Surface.Opacity = expanded ? 1 : CompactOpacity;
        Surface.BeginAnimation(HeightProperty, null);
        Surface.BeginAnimation(WidthProperty, null);
        Surface.CornerRadius = new CornerRadius(0, 0, expanded ? 21 : 15, expanded ? 21 : 15);
        layer.Children.Clear();
        scroller = null;
        brand = null;
        FrameworkElement view = expanded ? ExpandedView() : Compact();
        double width = expanded ? Wide : compactWidth;
        Surface.Width = width;
        view.Width = width;
        view.Measure(new Size(width, MaxHeightDip));
        var height = Math.Min(MaxHeightDip, Math.Ceiling(view.DesiredSize.Height));
        Surface.Height = height;
        layer.Children.Add(view);
        if (expanded && wasExpanded && height + 1 < oldHeight) Session.ProtectResize(Native.Now);
        if (Motion)
        {
            if (visible && expanded && oldOpacity < 1)
                Surface.BeginAnimation(OpacityProperty, Ease(oldOpacity, 1, 130));
            bool entering = !visible || !wasExpanded && expanded;
            if (Math.Abs(height - oldHeight) > .9 || entering)
                Surface.BeginAnimation(HeightProperty, Ease(visible ? oldHeight : Math.Min(height, 16), height, entering ? 280 : 220));
            if (!visible || Math.Abs(width - oldWidth) > .9)
                Surface.BeginAnimation(WidthProperty, Ease(visible ? oldWidth : Math.Min(width, 140), width, 255));
            if (entering || lastPage != Session.Page)
            {
                view.BeginAnimation(OpacityProperty, Ease(0.3, 1, 180));
                var move = new TranslateTransform();
                view.RenderTransform = move;
                move.BeginAnimation(TranslateTransform.YProperty, Ease(entering ? -6 : 5, 0, 195));
            }
        }
        if (!IsVisible)
        {
            PositionPanel();
            Show();
        }
        PositionPanel();
        if (scroll > 0) scroller?.ScrollToVerticalOffset(scroll);
        wasExpanded = expanded;
        lastPage = Session.Page;
        EndRender();
    }

    internal void PositionPanel()
    {
        if (disposed || host.Busy) return;
        int center = current.Center;
        double scale = 1;
        if (Session.PreviewPage != null && host.VisibleSettings is { } window &&
            window.PreviewButton is { } button && Native.Bounds(window) is { } bounds)
        {
            int width = (int)Math.Ceiling(Wide * current.Scale);
            // Opening starts at 16 DIP. Reserve the final footprint immediately.
            var height = (double)Surface.GetAnimationBaseValue(HeightProperty);
            var regular = new RectPx(center - width / 2, current.Work.Top, width,
                (int)Math.Ceiling(Math.Max(height, Surface.ActualHeight) * current.Scale));
            var position = PreviewLayout.Place(current.Work, regular, bounds, button, VisualTreeHelper.GetDpi(window).DpiScaleX);
            center = position.Left + position.Width / 2;
            scale = (double)position.Width / width;
        }
        Surface.RenderTransform = scale < 1 ? new ScaleTransform(scale, scale) : Transform.Identity;
        Native.Position(handle, current, Wide, MaxHeightDip, center);
    }

    private void CollapseView(bool dock)
    {
        var transition = closing = new object();
        wasExpanded = false;
        scroller = null;
        brand = null;
        Surface.IsHitTestVisible = dock;
        var previous = layer.Children[0];
        previous.IsHitTestVisible = false;

        // Freeze an interrupted opening at its current size. Only the clip and
        // opacity change while closing, so the module tree keeps its layout.
        double width = Surface.ActualWidth, height = Surface.ActualHeight;
        Surface.Width = width;
        Surface.Height = height;
        Surface.BeginAnimation(WidthProperty, null);
        Surface.BeginAnimation(HeightProperty, null);
        var island = dock ? Compact() : null;
        if (island != null)
        {
            island.VerticalAlignment = VerticalAlignment.Top;
            layer.Children.Add(island);
            island.Opacity = 0;
            Fade(island, 1, 135, 145);
        }
        Fade(previous, 0, 110);
        // During collapse the surface can still be as large as the previous page.
        // Only a pointer inside the final compact shape should keep it opaque.
        var cursor = Mouse.GetPosition(Surface);
        bool overDock = island != null && !Options.Hover && cursor.Y >= 0 && cursor.Y < island.Height &&
            Math.Abs(cursor.X - width / 2) < island.Width / 2;
        Fade(Surface, !dock ? 0 : overDock ? 1 : Options.IslandOpacity / 100d, 155, 125);

        double endWidth = island?.Width ?? Math.Min(width, 140);
        double endHeight = island?.Height ?? 16;
        // Keep the top edge square and the two bottom corners rounded.
        var mask = new RectangleGeometry(new Rect(0, -15, width, height + 15), 15, 15);
        Surface.Clip = mask;
        var end = new Rect((width - endWidth) / 2, -15, endWidth, endHeight + 15);
        var shrink = new RectAnimationUsingKeyFrames();
        shrink.KeyFrames.Add(new SplineRectKeyFrame(end, KeyTime.FromTimeSpan(TimeSpan.FromMilliseconds(280)),
            new KeySpline(.32, 0, .20, 1)));
        shrink.Completed += (_, _) =>
        {
            if (disposed || closing != transition) return;
            if (island == null) { ReleaseView(transition); return; }
            closing = null;
            layer.Children.Remove(previous);
            Surface.Width = endWidth;
            Surface.Height = endHeight;
            Surface.CornerRadius = new CornerRadius(0, 0, 15, 15);
            Surface.Clip = null;
            Surface.Opacity = CompactOpacity;
            Surface.BeginAnimation(OpacityProperty, null);
            island.Opacity = 1;
            island.BeginAnimation(OpacityProperty, null);
            PositionPanel();
        };
        mask.BeginAnimation(RectangleGeometry.RectProperty, shrink);

        static void Fade(UIElement view, double to, int duration, int delay = 0)
        {
            var fade = Ease(view.Opacity, to, duration, true);
            fade.BeginTime = TimeSpan.FromMilliseconds(delay);
            fade.FillBehavior = FillBehavior.HoldEnd;
            view.BeginAnimation(OpacityProperty, fade);
        }
    }

    private void ClearView()
    {
        wasExpanded = false;
        Surface.IsHitTestVisible = false;
        Surface.Clip = null;
        Surface.Opacity = 0;
        Surface.BeginAnimation(OpacityProperty, null);
        layer.Children.Clear();
        scroller = null;
        brand = null;
    }

    private void ReleaseView(object transition)
    {
        if (disposed || closing != transition) return;
        // Submit an empty surface before hiding the reusable layered window.
        ClearView();
        Dispatcher.InvokeAsync(() =>
        {
            if (disposed || closing != transition) return;
            closing = null;
            Hide();
        }, DispatcherPriority.Background);
    }

    private FrameworkElement ExpandedView()
    {
        var header = Header();
        var stack = new StackPanel { Margin = new Thickness(15, 0, 15, 15) };
        foreach (var module in Model.OnPage(Session.Page))
        {
            var info = Model.Info(module.Id);
            var view = BuildModule(module.Id, out var receiver);
            bool config = Workspace.BuiltIns.Any(item => item.Id == module.Id) || Model.Cards.ContainsKey(module.Id) ||
                          host.HasCustomSettings(module.Id);
            var card = Card(info.Icon, info.Title, view, config ? () => host.Configure(module.Id) : null);
            card.Tag = module.Id;
            if (receiver != null)
                ModuleDrop.Attach(card, () => !disposed && !host.Busy && Session.Expanded &&
                    visibleCards.Contains(module.Id) ? receiver() : null, Feedback);
            if (stack.Children.Count > 0) card.Margin = new Thickness(0, 8, 0, 0);
            stack.Children.Add(card);
        }
        if (stack.Children.Count == 0)
            stack.Children.Add(Empty("\uE710", "本页还没有模块", "在设置中启用模块或将模块移到本页", "打开设置", host.OpenSettings));
        scroller = new ScrollViewer
        {
            Content = stack, MaxHeight = MaxHeightDip - HeaderHeight, VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
            HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled, CanContentScroll = false, Focusable = false,
            PanningMode = PanningMode.VerticalOnly
        };
        scroller.Resources[typeof(ScrollBar)] = ScrollStyle;
        scroller.SizeChanged += FitExpandedContent;
        scroller.Loaded += UpdateVisibleCards;
        scroller.ScrollChanged += UpdateVisibleCards;
        return Stack(header, scroller);
    }

    // A card can finish loading after the first measurement. Keep its controls
    // and scroll position intact while the outside edge follows the viewport.
    private void FitExpandedContent(object sender, SizeChangedEventArgs args)
    {
        if (disposed || host.Busy || !Session.Expanded || sender != scroller || !args.HeightChanged) return;
        double height = Math.Min(MaxHeightDip, Math.Ceiling(HeaderHeight + args.NewSize.Height));
        double target = (double)Surface.GetAnimationBaseValue(HeightProperty);
        if (Math.Abs(height - target) <= 1) return;
        if (height < target) Session.ProtectResize(Native.Now);
        double from = Surface.ActualHeight;
        Surface.Height = height;
        Surface.BeginAnimation(HeightProperty, Motion && from > 0 ? Ease(from, height, 220) : null);
        if (Session.PreviewPage != null) PositionPanel();
    }

    private FrameworkElement Header()
    {
        brand = Caption("NotchBase", 13, Ink, true);
        UpdateBrand();
        var mark = Block(new LinearGradientBrush(Color.FromRgb(0, 216, 194), Color.FromRgb(58, 206, 255), 0), 4);
        mark.Width = 16; mark.Height = 5;
        var title = Inline(mark.Gap(0, 0, 6), brand);
        title.HorizontalAlignment = HorizontalAlignment.Left;
        var row = new Grid { Height = HeaderHeight, Margin = new Thickness(15, 0, 15, 0) };
        row.Children.Add(title);
        var dots = Inline();
        dots.HorizontalAlignment = HorizontalAlignment.Center;
        if (Options.Pages > 1)
        {
            for (int i = 0; i < Options.Pages; i++)
            {
                int index = i;
                var active = i == Session.Page;
                var dot = Block(active ? Accent : Paint(0x636365), 3);
                dot.Height = 5; dot.Width = active ? 14 : 5;
                dots.Children.Add(Tap(dot, $"第 {index + 1} 页", () => Navigate(index - Session.Page),
                    Options.Pages > 4 ? 18 : 22, 22, Brushes.Transparent));
            }
        }
        row.Children.Add(dots);
        var buttons = Inline(
            Tool("\uE718", Session.Pinned ? "取消固定" : "固定面板", () =>
            {
                Session.TogglePin();
                host.PreviewChanged();
                Refresh();
            }, Session.Pinned),
            Tool("\uE713", "设置", host.OpenSettings).Gap(5),
            Tool("\uE70E", "收起面板", Collapse).Gap(5));
        buttons.HorizontalAlignment = HorizontalAlignment.Right;
        row.Children.Add(buttons);
        return row;
    }

    public void Dispose()
    {
        if (disposed) return;
        disposed = true;
        if (!testing) SystemEvents.DisplaySettingsChanged -= ScreenChange;
        pointer.Stop(); feedback.Stop(); StopUpdates();
        source.RemoveHook(Messages);
        Close();
    }
}
