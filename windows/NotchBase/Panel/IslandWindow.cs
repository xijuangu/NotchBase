using System;
using System.Collections.Generic;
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
    private readonly Dictionary<string, int> pages = [];
    private Display[] screens = Display.All();
    private Display current;
    private long? hoverAt;
    private long lastScroll, lastDisplayCheck;
    private bool waitForExit, disposed, outgoing, armed;
    private object? closing;
    private int menuCount;
    private string? recipient;
    private long leaveDragAt;
    private bool wasExpanded;
    private TextBlock? brand;
    private string? message;
    private ScrollViewer? scroller;
    private int lastPage = -1;
    private double Wide => Math.Min(412, current.Width);
    private double MaxHeightDip => Math.Max(130, Math.Min(820, current.Height - 16));
    private bool Motion => !Options.ReduceMotion && SystemParameters.ClientAreaAnimation && !testing;
    private Preferences Options => host.Options;
    private Workspace Model => host.Workspace;
    private Countdown Clock => host.Timer;
    private Shelves Shelf => host.Shelves;
    public PanelSession Session { get; }
    public Border Surface { get; } = new()
    {
        VerticalAlignment = VerticalAlignment.Top, HorizontalAlignment = HorizontalAlignment.Center,
        ClipToBounds = true, Background = Brushes.Black, RenderTransformOrigin = new Point(.5, 0)
    };
    public bool Interacting => outgoing || armed || recipient != null || menuCount > 0;
    public bool InFullScreen => Native.FullScreen(current, handle);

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
        Surface.AllowDrop = true;
        Surface.PreviewDragEnter += DragUpdate;
        Surface.PreviewDragOver += DragUpdate;
        Surface.PreviewDragLeave += (_, _) => { if (recipient != null) leaveDragAt = Native.Now + 100; };
        Surface.PreviewDrop += Accept;
        Surface.PreviewMouseRightButtonUp += (_, e) => { e.Handled = true; host.OpenActions(); };
        Surface.PreviewMouseWheel += Wheel;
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
        Shelf.ForgetUndo();
        Session.Navigate(delta, Native.Now);
        if (Options.RememberPage && Session.PreviewPage == null) host.Save();
        Refresh();
        if (Session.PreviewPage != null) host.PreviewChanged();
    }

    public void Open(int? page, int hold = 350)
    {
        if (disposed) return;
        if (!Session.Expanded) current = SelectedDisplay();
        waitForExit = armed = false;
        hoverAt = null;
        Session.Open(page, Native.Now, hold);
        Refresh();
    }

    public void Collapse()
    {
        if (disposed) return;
        bool preview = Session.PreviewPage != null;
        Session.Collapse();
        WaitOutside();
        Shelf.ForgetUndo();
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

    public void ResetList(string id)
    {
        pages[id] = 0;
        Refresh();
    }

    public void HoldMenu(ContextMenu menu)
    {
        ++menuCount;
        menu.Closed += (_, _) => { menuCount = Math.Max(0, menuCount - 1); Session.ProtectResize(Native.Now); };
    }

    private void Observe()
    {
        if (disposed || host.Busy || menuCount > 0 || outgoing || !Native.Cursor(out var point)) return;
        long now = Native.Now;
        bool held = Native.LeftDown;
        var screen = Session.Expanded || armed ? current : Display.Select(screens, Options.Display, point);
        if (recipient != null && (leaveDragAt > 0 && now >= leaveDragAt || !held && now - lastDrag > 220))
        {
            Disarm();
            return;
        }
        if (recipient != null) return;

        if (Session.Expanded)
        {
            bool inside = screen.Near(point, Surface.ActualWidth + 5, Surface.ActualHeight + 3);
            if (Session.ShouldClose(inside, held || Native.OtherDown, now)) Collapse();
            return;
        }
        bool hot = screen.Near(point, Options.Island ? 152 : 168, Options.Island ? 34 : 5);
        bool dragZone = held && screen.Near(point, Wide, 78);
        if (armed)
        {
            if (!dragZone || Native.IsMoving()) Disarm();
            return;
        }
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
        if (!Options.Hover || !hot && !dragZone) return;
        bool dragAvailable = Model.Active(Workspace.Files) || Model.Active(Workspace.Text);
        bool moving = Native.IsMoving();
        if (held && hot && moving) WaitOutside();
        var action = EdgePolicy.Decide(new(held ? dragZone && dragAvailable : hot, held, moving,
            Native.OtherDown, Native.FullScreen(screen, handle), Options.Hover,
            hoverAt.HasValue && now - hoverAt >= Options.OpenDelay, !held && waitForExit, IsMouseCaptureWithin));
        if (action == EdgeAction.Open) Open(null);
        if (action == EdgeAction.ArmDrop)
        {
            current = screen;
            armed = true;
            Refresh();
        }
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
        pointer.Interval = TimeSpan.FromMilliseconds(Session.Expanded || armed || recipient != null ? 40 : 85);
        bool hidden = !Options.Island && !Options.Hover && !Session.Expanded;
        if (!testing && (hidden || Session.Pinned) && !armed && recipient == null)
            pointer.Stop();
        else if (!testing && !pointer.IsEnabled) pointer.Start();
    }

    public void Refresh()
    {
        if (disposed) return;
        if (host.Busy)
        {
            pointer.Stop();
            StopUpdates();
            closing = null;
            if (IsVisible) Hide();
            return;
        }
        IdleRate();
        double oldHeight = Surface.ActualHeight;
        double oldWidth = Surface.ActualWidth;
        double scroll = Session.Page == lastPage && wasExpanded ? scroller?.VerticalOffset ?? 0 : 0;
        bool visible = IsVisible && closing == null;
        bool expanded = Session.Expanded && !armed;
        BeginRender();
        if (!expanded && !armed && recipient == null && (!Options.Island || InFullScreen))
        {
            EndRender();
            HidePanel();
            return;
        }
        closing = null;
        bool invisibleTarget = armed && recipient == null;
        // The drop prompt must never shrink away from the cursor that triggered it.
        var width = expanded || armed || recipient != null ? Wide : Math.Min(150, Wide);
        Surface.IsHitTestVisible = true;
        Surface.BeginAnimation(OpacityProperty, null);
        Surface.Opacity = 1;
        Surface.BeginAnimation(HeightProperty, null);
        Surface.BeginAnimation(WidthProperty, null);
        Surface.Width = width;
        Surface.CornerRadius = new CornerRadius(0, 0, expanded ? 21 : 15, expanded ? 21 : 15);
        Surface.Background = invisibleTarget ? new SolidColorBrush(Color.FromArgb(1, 0, 0, 0)) : Brushes.Black;
        layer.Children.Clear();
        layer.IsHitTestVisible = recipient == null;
        scroller = null;
        brand = null;
        FrameworkElement view = expanded ? ExpandedView() : recipient != null ? DropPrompt() :
            invisibleTarget ? new Grid { Height = 80 } : Compact();
        view.Width = width;
        view.Measure(new Size(width, MaxHeightDip));
        var height = Math.Min(MaxHeightDip, Math.Ceiling(view.DesiredSize.Height));
        Surface.Height = height;
        layer.Children.Add(view);
        if (recipient != null && expanded)
        {
            var prompt = DropPrompt();
            prompt.VerticalAlignment = VerticalAlignment.Center;
            layer.Children.Add(new Border
            {
                Background = new SolidColorBrush(Color.FromArgb(194, 0, 0, 0)),
                Height = height, Width = width, CornerRadius = Surface.CornerRadius, Child = prompt
            });
        }
        if (expanded && wasExpanded && height + 1 < oldHeight) Session.ProtectResize(Native.Now);
        if (Motion && !armed && recipient == null)
        {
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

    private void HidePanel()
    {
        if (!IsVisible || closing != null) return;
        var transition = closing = new object();
        bool animate = Motion && wasExpanded;
        wasExpanded = false;
        Surface.IsHitTestVisible = false;
        if (!animate) { ReleaseView(transition); return; }
        var fade = Ease(1, 0, 165, true);
        fade.Completed += (_, _) => ReleaseView(transition);
        Surface.BeginAnimation(OpacityProperty, fade);
        Surface.BeginAnimation(HeightProperty, Ease(Surface.ActualHeight, 8, 185, true));
    }

    private void ReleaseView(object transition)
    {
        if (disposed || closing != transition) return;
        // A layered window can retain its last pixels while hidden. Submit an empty
        // surface first so the previous drop prompt cannot flash on the next Show.
        Surface.Opacity = 0;
        Surface.BeginAnimation(OpacityProperty, null);
        layer.Children.Clear();
        scroller = null;
        brand = null;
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
            var view = BuildModule(module.Id);
            bool config = Workspace.BuiltIns.Any(item => item.Id == module.Id) || Model.Cards.ContainsKey(module.Id) ||
                          host.HasCustomSettings(module.Id);
            var card = Card(info.Icon, info.Title, view, config ? () => host.Configure(module.Id) : null);
            if (stack.Children.Count > 0) card.Margin = new Thickness(0, 8, 0, 0);
            stack.Children.Add(card);
        }
        if (stack.Children.Count == 0)
            stack.Children.Add(Empty("\uE710", "这一页还是空的", "从设置中移入模块", "选择模块", host.OpenSettings));
        scroller = new ScrollViewer
        {
            Content = stack, MaxHeight = MaxHeightDip - 50, VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
            HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled, CanContentScroll = false, Focusable = false,
            PanningMode = PanningMode.VerticalOnly
        };
        scroller.Resources[typeof(ScrollBar)] = ScrollStyle;
        var panel = Stack(header, scroller);
        return panel;
    }

    private FrameworkElement Header()
    {
        brand = Caption("NotchBase", 13, Ink, true);
        UpdateBrand();
        var mark = Block(new LinearGradientBrush(Color.FromRgb(0, 216, 194), Color.FromRgb(58, 206, 255), 0), 4);
        mark.Width = 16; mark.Height = 5;
        var title = Inline(mark.Gap(0, 0, 6), brand);
        title.HorizontalAlignment = HorizontalAlignment.Left;
        var row = new Grid { Height = 50, Margin = new Thickness(15, 0, 15, 0) };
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
            Tool("\uE70E", "收起", Collapse).Gap(5));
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
