using System;
using System.Collections.Generic;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Threading;
using NotchBase.SDK;

[SystemNotification("任务完成时发送系统通知")]
[NotchModule("org.example.session", "任务演练", Icon = "\uE916", Summary = "用模拟任务体验倒计时、双读数和快捷操作")]
public sealed class SessionModule : IDraftSettingsModule, IExtendedModuleActions, ICompactViewProvider, IModuleWithPendingWork, ICompactNoticeProvider, IModuleLayoutProvider
{
    public bool SingleAction => false;
    public IReadOnlyList<ModuleAction> ModuleActions =>
        [.. Enumerable.Range(1, 6).Select(n => new ModuleAction($"task-{n}", $"任务 {n}", () => Select(n))),
         new("start", "启动任务", Start), new("stop", "取消任务", Stop)];

    private readonly DispatcherTimer alarm = new();
    private IModuleContext? owner;
    private IModuleActivity? activity;
    private long? deadline;
    private int task = 1;
    public string? PendingWorkWarning => deadline != null ? "当前任务将中断。" : null;

    public void Activate(IModuleContext context)
    {
        owner = context;
        activity = (IModuleActivity)context;
        activity.Returning += FinishIfDue;
        activity.SettingsChanged += ReadOptions;
        ReadOptions();
        ((IModulePresentation)context).Resumed += FinishIfDue;
        alarm.Tick += OnTick;
    }

    public void Deactivate()
    {
        alarm.Stop();
        alarm.Tick -= OnTick;
        deadline = null;
        if (activity != null)
        {
            activity.Returning -= FinishIfDue;
            activity.SettingsChanged -= ReadOptions;
        }
        if (owner is IModulePresentation presentation) presentation.Resumed -= FinishIfDue;
        activity = null;
        owner = null;
    }

    private bool showReading;
    private void ReadOptions() => showReading = owner?.Read("showReading") != "no";

    public FrameworkElement CreateSettingsView(IModuleContext context)
    {
        var draft = (IModuleSettingsDraft)context;
        if (draft.RestoringDefaults) context.Write("showReading", null);
        return ModuleSettingsUI.Pair(ModuleSettingsUI.Label("显示第二个读数"),
            ModuleSettingsUI.Switch("显示第二个读数", context.Read("showReading") != "no",
                on => draft.CanSave = context.Write("showReading", on ? null : "no")));
    }

    private void Select(int n)
    {
        if (deadline != null) return;
        if (owner is not IModuleListStorage store) return;
        var recent = store.ReadList("recent");
        if (!store.WriteList("recent", new[] { $"任务 {n}" }.Concat(recent).Distinct().Take(6).ToArray())) return;
        task = n;
        (owner as IModuleInteraction)?.RefreshCard();
    }

    private void Start()
    {
        if (activity == null || deadline != null) return;
        deadline = activity.Milliseconds + 15_000;
        alarm.Interval = TimeSpan.FromSeconds(15);
        alarm.Start();
        activity.SetCompactPriority(CompactPriority.Active);
        (owner as IModuleInteraction)?.RefreshCard();
    }

    private void Stop()
    {
        alarm.Stop();
        deadline = null;
        activity?.SetCompactPriority(CompactPriority.None);
        (owner as IModuleInteraction)?.RefreshCard();
    }

    private void OnTick(object? sender, EventArgs args) => FinishIfDue();

    private void FinishIfDue()
    {
        if (deadline == null || activity == null || activity.Milliseconds < deadline) return;
        Stop();
        ((ICompactNoticeDelivery)owner!).Post(new(Left: new(NoticeIcon.Check, $"任务 {task} 完成")), NoticeKind.Result);
        ((ISystemNotificationHost)owner).PostSystemNotification($"任务 {task} 完成");
    }

    public FrameworkElement CreateCompactView(bool paired)
    {
        var row = new StackPanel { Orientation = Orientation.Horizontal, Width = paired ? 88 : 126 };
        row.Children.Add(ModuleCardUI.Caption("▲ 92%", 12, Brushes.Orange, true));
        if (showReading) row.Children.Add(ModuleCardUI.Caption("  ● 48%", 12, Brushes.SkyBlue, true));
        return row;
    }

    private void ShowRecent()
    {
        if (owner is not IModuleListStorage store || owner is not IModuleInteraction ui) return;
        var menu = new ContextMenu();
        foreach (var taskName in store.ReadList("recent"))
            menu.Items.Add(new MenuItem { Header = taskName, IsEnabled = false });
        if (menu.Items.Count == 0) ui.RunModal(() => MessageBox.Show("从快捷操作中选择一个任务。", "最近任务"));
        else ui.ShowMenu(menu);
    }

    public FrameworkElement CreateView(IModuleContext context) => new StackPanel
    {
        Children =
        {
            ModuleUI.Status($"任务 {task} · " + (deadline == null ? "等待开始" : "运行中")),
            ModuleUI.ActionButton("启动任务", Start, true),
            ModuleUI.ActionButton("取消任务", Stop),
            ModuleUI.ActionButton("最近任务", ShowRecent)
        }
    };

    public ModuleSize IdealSize(ModuleSpace space) => default;
    public void LayoutDidChange(ModuleAllocation allocation) { }
}
