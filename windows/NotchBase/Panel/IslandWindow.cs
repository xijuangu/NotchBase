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
    private nint displayRegistration;
    internal PanelHotKey Shortcut { get; }
    private readonly DispatcherTimer pointer = new(DispatcherPriority.Background);
    private readonly DispatcherTimer feedback = new(DispatcherPriority.Background) { Interval = TimeSpan.FromSeconds(1.5) };
    private readonly Grid root = new();
    private readonly Grid layer = new() { VerticalAlignment = VerticalAlignment.Top, ClipToBounds = true };
    private Display[] screens = Display.All();
    private Display current;
    private readonly EdgePolicy edge;
    private EdgeStrip? strip;
    private PointerSample pointerSample;
    private bool windowWarning;
    private long lastScroll, lastDisplayCheck;
    private bool disposed;
    private object? closing;
    private int menuCount;
    private bool wasExpanded;
    private TextBlock? brand;
    private string? message;
    private ScrollViewer? scroller;
    private int lastPage = -1;
    private const double HeaderHeight = 50;
    private double CompactWidthLimit => Math.Min(IndicatorLine.MaxWidth, current.Width);
    private double Wide => Session.Expanded ? Math.Min(pageWidth, current.Width) : CompactWidthLimit;
    private double MaxHeightDip => Math.Max(130, Math.Min(820, current.Height - 16));
    private bool Motion => !Options.ReduceMotion && (testing || SystemParameters.ClientAreaAnimation);
    private Preferences Options => host.Options;
    private Workspace Model => host.Workspace;
    private Countdown Clock => host.Timer;
    private double CompactOpacity => edge.Opacity(pointerSample, strip?.IsVisible == true) / 100d;
    public PanelSession Session { get; }
    public Border Surface { get; } = new()
    {
        VerticalAlignment = VerticalAlignment.Top, HorizontalAlignment = HorizontalAlignment.Center,
        ClipToBounds = true, Background = Brushes.Black, RenderTransformOrigin = new Point(.5, 0)
    };
    public bool Interacting => menuCount > 0;
    public bool InFullScreen => Native.FullScreen(current, handle);
    internal bool CanRevealAutomatically => !disposed && !Interacting && !Session.Expanded && !Session.Pinned &&
        edge.CanReveal(IsMouseCaptureWithin || Native.MouseButtons().Held || Native.ForegroundIsInteracting(), Native.FullScreen(SelectedDisplay(), handle));

    public IslandWindow(DesktopHost owner, bool testing)
    {
        this.testing = testing;
        host = owner;
        Session = new PanelSession(Model);
        edge = new EdgePolicy(Options);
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
        handle = new WindowInteropHelper(this).EnsureHandle();
        source = HwndSource.FromHwnd(handle)!;
        Shortcut = new PanelHotKey(handle);
        source.AddHook(Messages);
        pointer.Tick += (_, _) => Observe();
        feedback.Tick += (_, _) => { feedback.Stop(); message = null; UpdateBrand(); };
        InitUpdates();
        InitNotices();
    }

    public void Start()
    {
        if (!testing)
        {
            SystemEvents.DisplaySettingsChanged += ScreenChange;
            displayRegistration = Native.WatchSessionDisplay(handle);
        }
        Refresh();
    }

    private void ScreenChange(object? sender, EventArgs e) => Dispatcher.InvokeAsync(DisplaysChanged);
    public void DisplaysChanged()
    {
        if (disposed) return;
        edge.Reset();
        screens = Display.All();
        current = SelectedDisplay();
        if (!ResizePage()) Refresh();
    }

    private Display SelectedDisplay()
    {
        Native.Cursor(out var p);
        return Display.Select(screens, Options.Display, p);
    }

    private nint Messages(nint window, int messageId, nint w, nint l, ref bool handled)
    {
        if (messageId == Native.WmPowerBroadcast && Native.SessionDisplayState(w, l) is { } state)
        {
            Dispatcher.InvokeAsync(() => host.SessionDisplayChanged(state), DispatcherPriority.Send);
            handled = true;
            return 1;
        }
        if (messageId == PanelHotKey.Message && Shortcut.IsActive(w))
        {
            handled = true;
            if (!Interacting) host.TogglePanel();
            return 0;
        }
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
        if (!Session.Expanded || savedCards != null || Interacting || e.Delta == 0 || Options.Pages <= 1) return;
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
        edge.Reset();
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
        edge.SuppressUntilExit();
        Refresh();
        if (preview) host.PreviewChanged();
    }

    public void PreferencesChanged()
    {
        edge.Reset();
        current = SelectedDisplay();
        Session.ProtectResize(Native.Now);
        if (widthTier != Options.PanelWidth && ResizePage()) return;
        Refresh();
    }

    public void PreviewIslandOpacity() => UpdateCompactOpacity(animate: false);

    private void UpdateCompactOpacity(bool animate)
    {
        if (disposed || !IsVisible || !ShowCompact || Session.Expanded || closing != null) return;
        var from = Surface.Opacity;
        var target = CompactOpacity;
        if ((double)Surface.GetAnimationBaseValue(OpacityProperty) == target && animate) return;
        Surface.Opacity = target;
        Surface.BeginAnimation(OpacityProperty, animate && Motion && from != target ? Ease(from, target, 120) : null);
        NoticeOpacityChanged();
    }

    public void HoldMenu(ContextMenu menu)
    {
        edge.SuppressUntilExit();
        ++menuCount;
        Notices.SetPaused(true, NoticePause.Menu);
        UpdateEdgeStrip(false);
        UpdateCompactOpacity(animate: true);
        menu.Closed += (_, _) =>
        {
            menuCount = Math.Max(0, menuCount - 1);
            Notices.SetPaused(Interacting, NoticePause.Menu);
            Session.ProtectResize(Native.Now);
            if (!disposed && !Interacting && !host.Busy && !Session.Expanded) Observe();
        };
    }

    private void UpdateEdgeStrip(bool show)
    {
        if (!show)
        {
            if (strip?.IsVisible == true) strip.Hide();
            return;
        }
        strip ??= new EdgeStrip(BeginEdgeClick);
        if (strip.Place(current)) return;
        strip.Hide();
        if (!windowWarning) host.Notify("顶边点击暂不可用，可从任务栏打开面板。");
        windowWarning = true;
    }

    internal Action BeginEdgeClick()
    {
        // The line can still be at 0% before the next pointer sample. Remember
        // its identity now, then check readability after lighting the edge.
        var pressed = DisplayedNotice?.Id;
        return () =>
        {
            if (!disposed && !Session.Expanded && !host.Busy && !Interacting && edge.ClickableEdge &&
                !InFullScreen && !Native.MouseButtons().Held && !Native.ForegroundIsInteracting())
            {
                pointerSample = CompactPointer();
                UpdateCompactOpacity(animate: false);
                Wake(0, pressed == WakeTarget ? pressed : null);
            }
        };
    }

    private void Observe()
    {
        if (disposed || host.Busy || Interacting || !Native.Cursor(out var point)) return;
        long now = Native.Now;
        var buttons = Native.MouseButtons();
        SampleNoticePause(buttons.Held);
        if (Session.Expanded)
        {
            bool inside = current.Near(point, Surface.ActualWidth + 5, Surface.ActualHeight + 3);
            if (Session.ShouldClose(inside, buttons.Held || IsMouseCaptureWithin, now)) Collapse();
            return;
        }

        var screen = Display.Select(screens, Options.Display, point);
        bool onIsland = ShowCompact && screen.Near(point, compactWidth, compactHeight);
        bool atEdge = EdgePolicy.TopEdge(screen.Work, screen.Scale).Contains(point);
        bool hot = edge.CanDwell(atEdge, onIsland);
        bool checkDisplay = (ShowCompact || edge.ClickableEdge) &&
                            (screen != current || now - lastDisplayCheck >= 400);
        bool full = hot || atEdge && edge.ClickableEdge || checkDisplay
            ? Native.FullScreen(screen, handle) : pointerSample.FullScreen;
        if (checkDisplay) lastDisplayCheck = now;
        if (checkDisplay && screen != current || ShowCompact && IsVisible == full && closing == null && (checkDisplay || full))
        {
            current = screen;
            Refresh();
        }

        // The edge window owns an ongoing click until mouse-up. A drag started
        // elsewhere, or a native menu, temporarily disarms that window instead.
        bool busy = buttons.Held || IsMouseCaptureWithin || (hot || edge.ClickableEdge) && Native.ForegroundIsInteracting();
        bool activeStrip = edge.ClickableEdge && !full && (!busy || strip?.IsMouseCaptured == true);
        bool stripChanged = activeStrip != (strip?.IsVisible == true);
        if (stripChanged) UpdateEdgeStrip(activeStrip);

        // Recent catches clicks that fit between two samples. Only a mouse
        // gesture should cancel a dwell, not unrelated keyboard input.
        var sample = new PointerSample(screen.Id, atEdge, onIsland, busy, buttons.Recent, full);
        if (stripChanged || sample != pointerSample)
        {
            pointerSample = sample;
            UpdateCompactOpacity(animate: true);
        }
        if (edge.Observe(sample, now)) Wake(0, WakeTarget);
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
        pointer.Interval = TimeSpan.FromMilliseconds(Session.Expanded && !Session.Pinned ? 40 : 85);
        bool hidden = !ShowCompact && Options.EdgeWake == EdgeWake.Off && !Session.Expanded;
        if (!testing && (host.Busy || Notices.IsAway || (hidden || Session.Pinned) && Notices.Current == null))
            pointer.Stop();
        else if (!testing && !pointer.IsEnabled) pointer.Start();
    }

    public void Refresh()
    {
        if (disposed) return;
        DetachNotice();
        Notices.SetPaused(host.Busy, NoticePause.Dialog);
        if (host.Busy)
        {
            pointer.Stop();
            edge.Reset();
            UpdateEdgeStrip(false);
            BeginRender();
            closing = null;
            ClearView();
            EndRender();
            if (IsVisible) Hide();
            return;
        }
        IdleRate();
        bool passive = !Session.Expanded && (!ShowCompact || Options.ClickThrough);
        if (!Native.PrepareWindow(handle, passive) || IsVisible && !Native.WindowReady(handle, passive))
        {
            WindowUnavailable();
            return;
        }
        var clip = (Surface.Clip as RectangleGeometry)?.Rect;
        double oldHeight = clip?.Bottom ?? Surface.ActualHeight;
        double oldWidth = clip?.Width ?? Surface.ActualWidth;
        double oldOpacity = Surface.Opacity;
        double scroll = Session.Page == lastPage && wasExpanded
            ? savedCards != null ? savedOffset : scroller?.VerticalOffset ?? 0 : 0;
        bool visible = IsVisible && (closing == null || clip != null && oldOpacity > 0);
        bool expanded = Session.Expanded;
        bool full = !expanded && InFullScreen;
        pointerSample = pointerSample with { FullScreen = full };
        UpdateEdgeStrip(!expanded && edge.ClickableEdge && !full && !Interacting &&
            (strip?.IsMouseCaptured == true || !Native.ForegroundIsInteracting() && !Native.MouseButtons().Held));
        BeginRender();
        if (!expanded)
        {
            bool dock = ShowCompact && !full;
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
        Surface.BeginAnimation(HeightProperty, null);
        Surface.BeginAnimation(WidthProperty, null);
        Surface.CornerRadius = new CornerRadius(0, 0, expanded ? 21 : 15, expanded ? 21 : 15);
        layer.Children.Clear();
        scroller = null;
        brand = null;
        titleSlot = null;
        FrameworkElement view = expanded ? ExpandedView() : CompactView();
        pointerSample = expanded ? default : CompactPointer();
        Surface.Opacity = expanded ? 1 : CompactOpacity;
        double width = expanded ? Wide : compactWidth;
        Surface.Width = width;
        view.Width = width;
        view.Measure(new Size(width, MaxHeightDip));
        var height = Math.Min(MaxHeightDip, Math.Ceiling(view.DesiredSize.Height));
        Surface.Height = height;
        layer.Children.Add(view);
        if (expanded && wasExpanded && (height + 1 < oldHeight || width + 1 < oldWidth))
            Session.ProtectResize(Native.Now);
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
            if (!Native.WindowReady(handle, passive))
            {
                WindowUnavailable();
                return;
            }
        }
        PositionPanel();
        if (scroll > 0) scroller?.ScrollToVerticalOffset(scroll);
        wasExpanded = expanded;
        lastPage = Session.Page;
        EndRender();
    }

    private PointerSample CompactPointer()
    {
        if (!Native.Cursor(out var point)) return default;
        return new(current.Id, EdgePolicy.TopEdge(current.Work, current.Scale).Contains(point),
            current.Near(point, compactWidth, compactHeight), Interacting || Native.MouseButtons().Held || Native.ForegroundIsInteracting());
    }

    private void WindowUnavailable()
    {
        // Never leave a broken passive overlay blocking the foreground application.
        closing = null;
        UpdateEdgeStrip(false);
        if (Session.Expanded) Session.Collapse();
        BeginRender();
        ClearView();
        EndRender();
        if (IsVisible) Hide();
        if (!windowWarning) host.Notify("面板暂时隐藏，请从任务栏的 NotchBase 图标重新打开。");
        windowWarning = true;
        IdleRate();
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
        if (strip?.IsVisible == true && !edge.PassThrough) UpdateEdgeStrip(true);
    }

    private void CollapseView(bool dock)
    {
        var transition = closing = new object();
        wasExpanded = false;
        scroller = null;
        brand = null;
        titleSlot = null;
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
        var island = dock ? CompactView() : null;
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
        pointerSample = dock ? CompactPointer() : default;
        Fade(Surface, dock ? CompactOpacity : 0, 155, 125);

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
            pointerSample = CompactPointer();
            Surface.Opacity = CompactOpacity;
            Surface.BeginAnimation(OpacityProperty, null);
            island.Opacity = 1;
            island.BeginAnimation(OpacityProperty, null);
            reflowIndicators?.Invoke();
            NoticeOpacityChanged();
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
        DetachNotice();
        wasExpanded = false;
        Surface.IsHitTestVisible = false;
        Surface.Clip = null;
        Surface.Opacity = 0;
        Surface.BeginAnimation(OpacityProperty, null);
        layer.Children.Clear();
        scroller = null;
        brand = null;
        titleSlot = null;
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
        const double inset = PageMeasurement.PageInset;
        var stack = new StackPanel { Margin = new Thickness(inset, 0, inset, inset) };
        foreach (var module in Model.OnPage(Session.Page))
        {
            var info = Model.Info(module.Id);
            var view = BuildModule(module.Id, out var receiver);
            bool config = Workspace.BuiltIns.Any(item => item.Id == module.Id) || Model.Cards.ContainsKey(module.Id) ||
                          host.HasCustomSettings(module.Id);
            var card = Card(info.Icon, info.Title, FitCard(module.Id, view), config ? () => host.ConfigureFromCard(module.Id) : null);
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
        MeasurePage(0);
        scroller.ScrollChanged += ScrollbarChanged;
        scroller.SizeChanged += FitExpandedContent;
        scroller.Loaded += UpdateVisibleCards;
        scroller.ScrollChanged += UpdateVisibleCards;
        resultSlot = new Border { Height = 0 };
        return Stack(Header(), resultSlot, scroller);
    }

    // A card can finish loading after the first measurement. Keep its controls
    // and scroll position intact while the outside edge follows the viewport.
    private void FitExpandedContent(object sender, SizeChangedEventArgs args)
    {
        if (disposed || host.Busy || !Session.Expanded || sender != scroller || !args.HeightChanged) return;
        FitExpandedHeight(args.NewSize.Height);
    }

    private void FitExpandedHeight(double viewportHeight)
    {
        double height = Math.Min(MaxHeightDip, Math.Ceiling(HeaderExtent + viewportHeight));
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
            NoticeBell().Gap(0, 0, 5),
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
        SetTitleSlot(row, title, dots, buttons);
        return row;
    }

    public void Dispose()
    {
        if (disposed) return;
        disposed = true;
        if (!testing) SystemEvents.DisplaySettingsChanged -= ScreenChange;
        if (displayRegistration != 0) Native.UnregisterPowerSettingNotification(displayRegistration);
        pointer.Stop(); feedback.Stop(); StopUpdates(); StopNotices();
        Shortcut.Dispose();
        strip?.Close();
        source.RemoveHook(Messages);
        Close();
    }
}
