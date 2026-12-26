using System;
using System.Collections.Generic;
using System.Globalization;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Documents;
using System.Windows.Threading;
using NotchBase.SDK;
using Tone = NotchBase.SDK.ModuleSettingsUI.Tone;
using static NotchBase.SDK.ModuleCardUI;

namespace NotchBase.FocusTimer;

[SystemNotification("计时结束时发送系统通知")]
[NotchModule("dev.notchbase.focus-timer", "专注计时", Icon = "\uE916", Summary = "设置专注和休息时长，到点提醒")]
public sealed partial class FocusTimerModule : IDraftSettingsModule, IModuleLayoutProvider, ICompactViewProvider,
    ICompactNoticeProvider, IModuleWithPendingWork, IExtendedModuleActions
{
    private IModuleContext? owner;
    private readonly DispatcherTimer alarm = new(DispatcherPriority.Normal);
    private readonly DispatcherTimer digits = new(DispatcherPriority.Background);
    private event Action? changed;
    private int revision;
    internal Countdown Clock { get; }
    internal bool ClockActive => digits.IsEnabled;
    public string? PendingWorkWarning => Clock.Busy ? "本轮计时将结束。" : null;

    public FocusTimerModule()
    {
        Clock = new(() => (owner as IModuleActivity)?.Milliseconds ?? 0);
        alarm.Tick += (_, _) => Refresh();
        digits.Tick += (_, _) => UpdateDigits();
    }

    public void Activate(IModuleContext context)
    {
        owner = context;
        var activity = (IModuleActivity)context;
        var presentation = (IModulePresentation)context;
        Clock.Configure(context.Read);
        activity.SettingsChanged += Reload;
        activity.Returning += Refresh;
        presentation.VisibilityChanged += Visibility;
        presentation.Resumed += Refresh;
    }

    public void Deactivate()
    {
        alarm.Stop();
        digits.Stop();
        if (owner is IModuleActivity activity)
        {
            activity.SettingsChanged -= Reload;
            activity.Returning -= Refresh;
        }
        if (owner is IModulePresentation presentation)
        {
            presentation.VisibilityChanged -= Visibility;
            presentation.Resumed -= Refresh;
        }
        changed = null;
        owner = null;
        Clock.Cancel();
    }

    public ModuleSize IdealSize(ModuleSpace space) =>
        space.Surface == ModuleSurface.Card ? new(Width: space.Available.Width) : default;
    public void LayoutDidChange(ModuleAllocation allocation) { }

    public bool SingleAction => true;
    public IReadOnlyList<ModuleAction> ModuleActions
    {
        get
        {
            if (owner == null) return [];
            var status = Clock.Status;
            bool rest = Clock.Rest;
            string title = status switch
            {
                TimerStatus.Running => "暂停", TimerStatus.Paused => "继续",
                TimerStatus.Finished => "再来一轮", _ => "开始"
            };
            return [new($"timer-{status}-{rest}", title + Clock.Phase, () =>
            {
                if (owner != null && Clock.ApplyShortcut(status, rest)) Refresh();
            })];
        }
    }

    private void Reload()
    {
        if (owner == null) return;
        Clock.Configure(owner.Read);
        Refresh();
    }

    private void Visibility(bool visible)
    {
        if (visible) UpdateDigits();
        else digits.Stop();
    }

    // Only the absolute deadline alarm runs offscreen. The next digit change can be
    // a fraction of a second away after a pause or when a new view becomes visible.
    private void UpdateDigits()
    {
        digits.Stop();
        if (owner is not IModulePresentation { IsVisible: true }) return;
        changed?.Invoke();
        long remaining = Clock.Milliseconds;
        if (Clock.Status != TimerStatus.Running || remaining <= 0) return;
        digits.Interval = TimeSpan.FromMilliseconds(Math.Max(50, (remaining - 1) % 1000 + 6));
        digits.Start();
    }

    internal void Refresh()
    {
        if (owner is not IModuleActivity activity) return;
        alarm.Stop();
        Clock.Tick();
        revision++;
        activity.SetCompactPriority(Clock.Status == TimerStatus.Ready ? CompactPriority.None : CompactPriority.Active);
        UpdateDigits();
        if (Clock.Status == TimerStatus.Running)
        {
            alarm.Interval = TimeSpan.FromMilliseconds(Math.Max(1, Clock.Milliseconds));
            alarm.Start();
        }
        if (Clock.TakeCompletion() is not { } round) return;
        string duration = round.Seconds switch
        {
            < 60 => $"{round.Seconds} 秒",
            _ when round.Seconds % 60 == 0 => $"{round.Seconds / 60} 分钟",
            _ => Countdown.Format(round.Seconds)
        };
        (owner as ICompactNoticeDelivery)?.Post(new(new(NoticeIcon.Timer, round.Phase + "结束"),
            new(Value: duration)), NoticeKind.Result);
        (owner as ISystemNotificationHost)?.PostSystemNotification($"{round.Phase}完成  ·  {Countdown.Format(round.Seconds)}");
    }

    private void EditTime()
    {
        (owner as IModuleInteraction)?.RunModal(() =>
        {
            if (Clock.Status is not (TimerStatus.Ready or TimerStatus.Paused)) return;
            var dialog = new TimeEditorWindow(Clock);
            if (dialog.ShowDialog() != true || owner == null) return;
            Clock.SetSeconds(dialog.Seconds);
            Refresh();
        });
    }

    public FrameworkElement CreateView(IModuleContext context) => LiveView(TimerControls);

    public FrameworkElement CreateCompactView(bool paired) => LiveView(() =>
    {
        bool paused = Clock.Status == TimerStatus.Paused;
        var phase = Caption(paused ? "暂停" : Clock.Phase, 12, Soft, true);
        var text = Caption("", paired ? 11 : 12, Accent, true);
        Typography.SetNumeralAlignment(text, FontNumeralAlignment.Tabular);
        var line = Line(phase, paired ? null : Gap(Glyph(paused ? "\uE769" : "\uE916", 13, Accent), 0, 0, 5), text);
        void Update()
        {
            text.Text = Clock.Status == TimerStatus.Finished ? "完成" : Countdown.Format(Clock.Seconds);
            AutomationProperties.SetName(line, $"{Clock.Phase} {text.Text}");
        }
        return (line, Update);
    }, paired ? 88 : 126);

    // Cards, compact buttons and transient measurement views have independent lifetimes.
    // Replace controls only when a command or phase transition changes their structure.
    private FrameworkElement LiveView(Func<(FrameworkElement Content, Action Update)> build, double width = double.NaN)
    {
        var root = new Border { Width = width, ClipToBounds = true };
        int drawn = -1;
        Action? update = null;
        void Render()
        {
            if (drawn != revision)
            {
                var view = build();
                root.Child = view.Content;
                update = view.Update;
                drawn = revision;
            }
            update?.Invoke();
        }
        Render();
        root.Loaded += (_, _) => { changed += Render; Render(); };
        root.Unloaded += (_, _) => changed -= Render;
        return root;
    }

    public FrameworkElement CreateSettingsView(IModuleContext context)
    {
        var draft = (IModuleSettingsDraft)context;
        int Default(string key, int fallback) => draft.RestoringDefaults
            ? fallback : Countdown.ReadSeconds(context.Read(key), fallback);
        var focus = new DurationFields(Default("FocusSeconds", Countdown.DefaultFocus), "专注");
        var rest = new DurationFields(Default("RestSeconds", Countdown.DefaultRest), "休息");
        var hint = ModuleSettingsUI.Label("", 13, Tone.Muted);
        void Validate()
        {
            bool valid = focus.Seconds > 0 && rest.Seconds > 0;
            draft.CanSave = valid &&
                context.Write("FocusSeconds", focus.Seconds?.ToString(CultureInfo.InvariantCulture)) &&
                context.Write("RestSeconds", rest.Seconds?.ToString(CultureInfo.InvariantCulture));
            hint.Text = !valid ? "每段至少 1 秒。小时范围为 0–99，分钟和秒为 0–59。" :
                !draft.CanSave ? "无法更新时长，请重试。" : "在这里设置默认时长。临时调整本轮时长，请点击面板上的时间。";
            hint.Foreground = ModuleSettingsUI.Color(draft.CanSave ? Tone.Muted : Tone.Error);
        }
        focus.Changed += Validate;
        rest.Changed += Validate;
        Validate();
        return Stack(ModuleSettingsUI.Group([
            ModuleSettingsUI.Pair(ModuleSettingsUI.Label("专注"), focus.View),
            ModuleSettingsUI.Pair(ModuleSettingsUI.Label("休息"), rest.View)
        ]), hint);
    }
}
