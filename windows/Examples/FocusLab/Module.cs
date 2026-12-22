using System;
using System.Globalization;
#if WINDOWS
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Media;
using System.Windows.Threading;
using NotchBase.SDK;

[NotchModule("org.example.focus-lab", "轻计时", Icon = "\uE823", Summary = "选择一段时间，到点提醒")]
public sealed class FocusLabModule : INotchModule
{
    private static readonly int[] Durations = [15, 60, 300, 900, 1500, 2700];
    private readonly FocusSession round = new();
    private IModuleContext? context;
    private IModulePresentation? presentation;
    private DispatcherTimer? alarm;
    private Action? render;

    public void Activate(IModuleContext context)
    {
        this.context = context;
        round.Reset(int.TryParse(context.Read("duration"), out int saved) &&
            Array.IndexOf(Durations, saved) >= 0 ? saved : 1500);
        alarm = new DispatcherTimer(DispatcherPriority.Normal);
        alarm.Tick += OnAlarm;
        presentation = context as IModulePresentation;
        if (presentation != null)
        {
            presentation.VisibilityChanged += OnVisibility;
            presentation.Resumed += Reconcile;
        }
        Refresh();
    }

    public void Deactivate()
    {
        if (alarm != null)
        {
            alarm.Stop();
            alarm.Tick -= OnAlarm;
            alarm = null;
        }
        if (presentation != null)
        {
            presentation.VisibilityChanged -= OnVisibility;
            presentation.Resumed -= Reconcile;
            presentation = null;
        }
        render = null;
        context = null;
        round.Reset(round.Seconds);
    }

    private void OnAlarm(object? sender, EventArgs args)
    {
        if (sender == alarm) Reconcile();
    }

    private void OnVisibility(bool visible) => Reconcile();
    private void Reconcile() => Refresh(round.Update(DateTimeOffset.UtcNow));

    private void Refresh(bool completed = false)
    {
        if (alarm == null) return;
        alarm.Stop();
        presentation?.SetCompactText(round.Text);
        render?.Invoke();
        if (round.NextUpdate(presentation?.IsVisible ?? render != null) is { } delay)
        {
            alarm.Interval = TimeSpan.FromMilliseconds(Math.Max(1, Math.Ceiling(delay.TotalMilliseconds)));
            alarm.Start();
        }
        // A rejected request leaves the completed round visible on the next visit.
        if (completed) presentation?.RequestReveal();
    }

    public FrameworkElement CreateView(IModuleContext owner)
    {
        var time = ModuleUI.Metric(round.Text, "剩余时间");
        var status = ModuleUI.Status("");
        status.Margin = new Thickness(10, 0, 0, 0);
        var primary = ModuleUI.ActionButton("开始", () =>
        {
            if (owner == context) Refresh(round.Toggle(DateTimeOffset.UtcNow));
        }, primary: true);
        primary.MinWidth = 70;
        var reset = ModuleUI.ActionButton("重置", () =>
        {
            if (owner != context) return;
            round.Reset(round.Seconds);
            Refresh();
        });
        reset.Margin = new Thickness(0, 0, 7, 0);
        var header = new DockPanel();
        DockPanel.SetDock(primary, Dock.Right);
        DockPanel.SetDock(reset, Dock.Right);
        header.Children.Add(primary);
        header.Children.Add(reset);
        header.Children.Add(time);
        header.Children.Add(status);

        var bar = ModuleUI.Progress(round.Progress, "剩余时间");
        bar.Margin = new Thickness(0, 11, 0, 10);
        var choices = new UniformGrid { Rows = 1, Columns = Durations.Length, Margin = new Thickness(-2, 0, -2, 0) };
        foreach (int seconds in Durations)
        {
            string title = seconds < 60 ? $"{seconds} 秒" : $"{seconds / 60} 分钟";
            var button = ModuleUI.ActionButton(title, () =>
            {
                if (owner != context || round.Running || round.Paused ||
                    !owner.Write("duration", seconds.ToString(CultureInfo.InvariantCulture))) return;
                round.Reset(seconds);
                Refresh();
            });
            button.Padding = new Thickness(0);
            button.Margin = new Thickness(2, 0, 2, 0);
            button.FontSize = 11;
            button.MinWidth = 0;
            button.Height = 26;
            choices.Children.Add(button);
        }
        var selected = new SolidColorBrush(Color.FromRgb(22, 62, 55));
        var ordinary = reset.Background;
        void Render()
        {
            time.Text = round.Text;
            bar.Value = round.Progress;
            status.Text = round.Finished ? "时间到" : round.Running ? "计时中" : round.Paused ? "已暂停" : "";
            string title = round.Finished ? "再来一次" : round.Running ? "暂停" : round.Paused ? "继续" : "开始";
            primary.Content = title;
            AutomationProperties.SetName(primary, title);
            reset.IsEnabled = round.Running || round.Paused || round.Finished;
            choices.IsEnabled = !round.Running && !round.Paused;
            for (int i = 0; i < Durations.Length; ++i)
            {
                var button = (Button)choices.Children[i];
                bool active = Durations[i] == round.Seconds;
                button.Background = active ? selected : ordinary;
                button.Foreground = active ? primary.Background : Brushes.White;
            }
        }

        var card = new StackPanel { Children = { header, bar, choices } };
        Render();
        card.Loaded += (_, _) =>
        {
            if (owner != context) return;
            render = Render;
            Reconcile();
        };
        card.Unloaded += (_, _) =>
        {
            if (render != Render) return;
            render = null;
            if (presentation == null) Reconcile();
        };
        return card;
    }
}
#endif

// Keep time independently from WPF. An invisible round only needs its deadline.
internal sealed class FocusSession
{
    private DateTimeOffset deadline;
    private TimeSpan remaining = TimeSpan.FromMinutes(25);
    public int Seconds { get; private set; } = 1500;
    public bool Running { get; private set; }
    public bool Paused { get; private set; }
    public bool Finished => remaining == TimeSpan.Zero;
    public double Progress => remaining.TotalSeconds / Seconds;
    public string Text => TimeSpan.FromSeconds(Math.Ceiling(remaining.TotalSeconds))
        .ToString(@"mm\:ss", CultureInfo.InvariantCulture);

    public void Reset(int seconds)
    {
        Seconds = seconds;
        remaining = TimeSpan.FromSeconds(seconds);
        Running = Paused = false;
    }

    public bool Toggle(DateTimeOffset now)
    {
        if (Running)
        {
            if (Update(now)) return true;
            Running = false;
            Paused = true;
        }
        else
        {
            if (Finished) Reset(Seconds);
            deadline = now + remaining;
            Running = true;
            Paused = false;
        }
        return false;
    }

    // Exactly one transition can report expiry, even if a wake and a queued tick coincide.
    public bool Update(DateTimeOffset now)
    {
        if (!Running) return false;
        remaining = TimeSpan.FromTicks(Math.Clamp((deadline - now).Ticks, 0, TimeSpan.FromSeconds(Seconds).Ticks));
        if (!Finished) return false;
        Running = false;
        return true;
    }

    public TimeSpan? NextUpdate(bool visible)
    {
        if (!Running) return null;
        return visible ? TimeSpan.FromTicks((remaining.Ticks - 1) % TimeSpan.TicksPerSecond + 1) : remaining;
    }
}
