using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Threading;
using Microsoft.Win32;
using NotchBase.Core;
using NotchBase.SDK;
using Forms = System.Windows.Forms;
using Drawing = System.Drawing;

namespace NotchBase.Desktop;

/// One host per desktop session. The overlay never has to own a modal or editable window.
internal sealed partial class DesktopHost : ISettingsHost, IDisposable
{
    private readonly StateStore disk;
    private readonly bool testing;
    private readonly Action<string> systemNotification;
    private readonly Func<string, string, bool>? confirm;
    private bool moduleRefreshQueued;
    private readonly DispatcherTimer alarm = new(DispatcherPriority.Normal);
    private Forms.NotifyIcon? tray;
    private Drawing.Icon? trayIcon;
    private SettingsWindow? settingsWindow;
    private Window? editor;
    private bool canClose, disposed, started;
    private int modalDepth;
    public Workspace Workspace { get; }
    public Preferences Options => Workspace.Settings;
    public Countdown Timer { get; }
    public NoticeQueue Notices { get; }
    public ExtensionCatalog Extensions { get; }
    public SDK.IModuleLayoutProvider? LayoutProvider(string id) => Extensions.LayoutProvider(id);
    public IslandWindow Panel { get; }
    public bool SafeMode => Extensions.SafeMode;
    public bool IsPlugin(string id) => Extensions.IsPlugin(id);
    public bool Busy => modalDepth > 0;
    internal SettingsWindow? VisibleSettings => settingsWindow is { IsVisible: true, WindowState: not WindowState.Minimized } ? settingsWindow : null;
    public int? PreviewPage => Panel.Session.PreviewPage;
    public IReadOnlyDictionary<string, string> Displays => Display.All().Select((s, i) =>
        (s.Id, Text: $"显示器 {i + 1}  ·  {s.Bounds.Width} × {s.Bounds.Height}" + (s.Primary ? "  主屏" : "")))
        .ToDictionary(s => s.Id, s => s.Text);

    private const string RunKey = @"Software\Microsoft\Windows\CurrentVersion\Run";
    private static string RunValue => $"\"{Environment.ProcessPath}\" --startup";
    public bool LaunchAtLogin
    {
        get
        {
            if (testing) return false;
            using var key = Registry.CurrentUser.OpenSubKey(RunKey);
            return string.Equals(key?.GetValue("NotchBase") as string, RunValue, StringComparison.OrdinalIgnoreCase);
        }
        set
        {
            if (testing || value == LaunchAtLogin) return;
            using var key = Registry.CurrentUser.CreateSubKey(RunKey);
            if (value) key.SetValue("NotchBase", RunValue);
            else key.DeleteValue("NotchBase", false);
        }
    }

    public DesktopHost(StateStore store, bool testing = false, bool safeMode = false, Func<long>? milliseconds = null,
        Action<string>? systemNotification = null, Action? resultSound = null, Func<string, string, bool>? confirm = null)
    {
        disk = store;
        this.testing = testing;
        this.confirm = testing ? confirm : null;
        this.systemNotification = systemNotification ?? Notify;
        var settings = disk.Load();
        Extensions = new ExtensionCatalog(settings, () => disk.Save(settings),
            text => App.Current.Dispatcher.InvokeAsync(() => { if (!disposed) Notify(text); }),
            store: disk, safeMode: safeMode);
        Extensions.Bundle<AIQuota.AIQuotaModule>();
        Workspace = new Workspace(settings, Extensions.Descriptors, Extensions.Bundles);
        Timer = new Countdown(settings, milliseconds ?? Native.TimerTime);
        Notices = new NoticeQueue(milliseconds ?? Native.NoticeTime, playSound: () =>
        {
            if (!disposed && settings.ResultNoticeSound)
                (resultSound ?? System.Media.SystemSounds.Asterisk.Play)();
        });
        Extensions.Notices = Notices;
        Panel = new IslandWindow(this, testing);
        Extensions.Milliseconds = milliseconds ?? Native.TimerTime;
        Extensions.SystemNotification = this.systemNotification;
        Extensions.OpenMenu = menu =>
        {
            if (Busy || disposed) return;
            Panel.HoldMenu(menu);
            menu.IsOpen = true;
        };
        Extensions.Modal = action => { if (!Busy && !disposed) Modal(action); };
        Extensions.Alert = Alert;
        Extensions.Refresh = QueueModuleRefresh;
        Extensions.Reveal = RevealIfIdle;
        Extensions.OpenSettings = ConfigureFromCard;
        alarm.Tick += (_, _) => RefreshTimer();
    }

    public void Start(bool welcome)
    {
        if (started) return;
        started = true;
        Extensions.Sync(Workspace);
        if (!testing)
        {
            trayIcon = Drawing.Icon.ExtractAssociatedIcon(Environment.ProcessPath!) ?? Drawing.SystemIcons.Application;
            tray = new Forms.NotifyIcon { Text = "NotchBase", Icon = trayIcon, Visible = true };
            // Pin the user's choice at mouse-down. A longer press can temporarily
            // hide the island before the shell delivers mouse-up.
            Guid? trayTarget = null;
            tray.MouseDown += (_, e) =>
            {
                if (e.Button == Forms.MouseButtons.Left) trayTarget = Panel.WakeTarget;
            };
            tray.MouseUp += (_, e) =>
            {
                var target = trayTarget;
                trayTarget = null;
                App.Current.Dispatcher.InvokeAsync(() =>
                {
                    if (disposed) return;
                    if (e.Button == Forms.MouseButtons.Left) ToggleFromTray(target);
                    if (e.Button == Forms.MouseButtons.Right) OpenActions();
                });
            };
            SystemEvents.PowerModeChanged += OnPower;
            SystemEvents.SessionSwitch += OnSessionSwitch;
        }
        Panel.Start();
        if (!testing && Options.PanelShortcut is { } saved)
        {
            ShortcutError = Panel.Shortcut.Change(saved, () => true);
            if (ShortcutError != null) Notify($"{saved.Label} 暂不可用。可在「面板与交互」中重新设置。");
        }
        if (welcome)
        {
            Save();
            Notify("鼠标移到屏幕顶边中央，稍作停留即可展开。右键点击任务栏的 NotchBase 图标可打开快捷操作。");
        }
        if (!testing && disk.RecoveryNotices.Count > 0)
            Alert(string.Join("\n\n", disk.RecoveryNotices));
    }

    private void OnSessionSwitch(object sender, SessionSwitchEventArgs e)
    {
        (NoticePause? Reason, bool Paused) change = e.Reason switch
        {
            SessionSwitchReason.SessionLock => (NoticePause.Lock, true),
            SessionSwitchReason.SessionUnlock => (NoticePause.Lock, false),
            SessionSwitchReason.RemoteDisconnect or SessionSwitchReason.ConsoleDisconnect => (NoticePause.Disconnect, true),
            SessionSwitchReason.RemoteConnect or SessionSwitchReason.ConsoleConnect => (NoticePause.Disconnect, false),
            _ => (null, false)
        };
        if (change.Reason is { } cause) Panel.Dispatcher.InvokeAsync(() =>
        {
            if (disposed) return;
            if (cause == NoticePause.Lock) SetSessionLocked(change.Paused);
            else Notices.SetPaused(change.Paused, cause);
        }, DispatcherPriority.Send);
    }

    internal void SetSessionLocked(bool locked)
    {
        if (disposed) return;
        if (!locked) CheckTimerOnReturn();
        Notices.SetLocked(locked);
    }

    internal void SessionDisplayChanged(int state)
    {
        if (disposed) return;
        if (state is 1 or 2) CheckTimerOnReturn();
        Notices.DisplayChanged(state);
    }

    private void CheckTimerOnReturn()
    {
        // The UI alarm may have been suspended. Account for a timer that
        // finished while away before closing that absence.
        if (Notices.IsAway) Extensions.Returning();
        if (Notices.IsAway && Timer.Status == TimerStatus.Running) RefreshTimer();
    }

    private void OnPower(object sender, PowerModeChangedEventArgs e)
    {
        if (e.Mode is not (PowerModes.Suspend or PowerModes.Resume)) return;
        Panel.Dispatcher.InvokeAsync(() =>
        {
            if (disposed) return;
            Notices.SetPaused(e.Mode == PowerModes.Suspend, NoticePause.Sleep);
            if (e.Mode == PowerModes.Suspend) return;
            Panel.DisplaysChanged();
            RefreshTimer();
            Extensions.Resume();
        }, DispatcherPriority.Send);
    }

    private void QueueModuleRefresh(string id, bool priorityChanged)
    {
        if (moduleRefreshQueued || disposed || !started || Busy || priorityChanged && Panel.Session.Expanded) return;
        moduleRefreshQueued = true;
        Panel.Dispatcher.InvokeAsync(() =>
        {
            moduleRefreshQueued = false;
            if (disposed || !started || Busy || !Workspace.Active(id) || priorityChanged &&
                (Panel.Session.Expanded || Options.IslandModules.Length != 0 || Notices.Current != null)) return;
            Panel.Session.ProtectResize(Native.Now);
            Panel.Refresh();
        }, DispatcherPriority.Render);
    }

    private bool RevealIfIdle(string id)
    {
        if (!started || disposed || Busy || editor != null || settingsWindow?.IsActive == true ||
            !Workspace.Active(id) || !Panel.CanRevealAutomatically) return false;
        Panel.Reveal(id, hold: 3800);
        return true;
    }

    public void RefreshTimer()
    {
        alarm.Stop();
        Timer.Tick();
        if (Timer.Status == TimerStatus.Finished)
        {
            if (Timer.TakeCompletion() is not { } round || !Workspace.Active(Workspace.Timer)) return;
            string duration = round.Seconds switch
            {
                < 60 => $"{round.Seconds} 秒",
                _ when round.Seconds % 60 == 0 => $"{round.Seconds / 60} 分钟",
                _ => Countdown.Format(round.Seconds)
            };
            PostNotice(Workspace.Timer, new(new(NoticeIcon.Timer, round.Phase + "结束"), new(Value: duration)));
            Panel.TimerChanged();
            if (Options.TimerSystemNotifications)
            {
                try { systemNotification($"{round.Phase}完成  ·  {Countdown.Format(round.Seconds)}"); }
                catch (Exception error) when (error is System.ComponentModel.Win32Exception or
                    InvalidOperationException or UnauthorizedAccessException)
                {
                    // The finished card remains available if Windows declines a balloon.
                }
            }
            return;
        }
        Panel.TimerChanged();
        if (Timer.Status == TimerStatus.Running)
        {
            alarm.Interval = TimeSpan.FromMilliseconds(Math.Max(1, Timer.Milliseconds));
            alarm.Start();
        }
    }

    public string? ShortcutError { get; private set; }

    public string? ChangeShortcut(PanelShortcut? next)
    {
        var saved = Options.PanelShortcut;
        var error = Panel.Shortcut.Change(next, () =>
        {
            Options.PanelShortcut = next;
            if (Save()) return true;
            Options.PanelShortcut = saved;
            return false;
        });
        if (error == null) ShortcutError = null;
        return error;
    }

    internal void ToggleFromTray(Guid? pressedNotice)
    {
        if (disposed) return;
        Notices.SetPaused(false, NoticePause.Gesture);
        TogglePanel(pressedNotice);
    }

    internal void TogglePanel() => TogglePanel(Panel.WakeTarget);

    private void TogglePanel(Guid? target)
    {
        if (disposed || Busy || settingsWindow?.RecordingShortcut == true) return;
        if (Panel.Session.Expanded) Panel.Collapse();
        else Panel.Wake(3000, target);
    }

    public void TogglePreview(int page)
    {
        Panel.Session.TogglePreview(page);
        Panel.Refresh();
    }

    public void EndPreview()
    {
        if (PreviewPage == null) return;
        Panel.Session.EndPreview();
        Panel.Refresh();
    }

    public void PreviewIslandOpacity() => Panel.PreviewIslandOpacity();
    public void PreviewChanged() => settingsWindow?.Refresh();

    public void OpenSettings()
    {
        if (editor?.IsVisible == true) { BringSettingsForward(editor); return; }
        if (Busy) { Application.Current.Windows.OfType<Window>().FirstOrDefault(w => w.IsActive)?.Activate(); return; }
        if (Panel.Session.Expanded && !Panel.Session.Pinned) Panel.Collapse();
        if (settingsWindow == null)
        {
            var window = new SettingsWindow(this);
            settingsWindow = window;
            void Reposition(object? sender, EventArgs args)
            {
                if (PreviewPage != null) Panel.PositionPanel();
            }
            window.LocationChanged += Reposition;
            window.SizeChanged += Reposition;
            window.Closed += (_, _) => { EndPreview(); settingsWindow = null; };
        }
        settingsWindow.Refresh();
        if (!settingsWindow.IsVisible) settingsWindow.Show();
        BringSettingsForward(settingsWindow);
    }

    // Windows may retain keyboard focus in the foreground app after a click on
    // the non-activating overlay. Only explicit settings requests raise a window.
    private static void BringSettingsForward(Window window)
    {
        if (window.WindowState == WindowState.Minimized) window.WindowState = WindowState.Normal;
        if (!window.IsVisible || !window.IsEnabled || Native.IsInForeground(window)) return;
        window.Activate();
        if (Native.IsInForeground(window) || window.Topmost) return;

        // Returning from the topmost band places this window above ordinary windows.
        // Leave focus with the other app if Windows declined the activation.
        try { window.Topmost = true; }
        finally { window.Topmost = false; }
    }

    public void Configure(string id) => Configure(id, VisibleSettings);

    public bool ConfigureFromCard(string id) =>
        started && !disposed && Panel.IsVisible && Panel.Session.Expanded && Workspace.Active(id) &&
        Configure(id, owner: null);

    private bool Configure(string id, SettingsWindow? owner)
    {
        if (disposed || Busy || editor != null || Workspace.Find(id) is not { Removed: false }) return false;
        if (IsPlugin(id) && !HasCustomSettings(id)) { InspectPlugin(id); return false; }
        bool presented = false;
        void ShowModuleSettings(Window dialog)
        {
            // A panel click does not activate the overlay. The active window cannot identify the entry point.
            dialog.ShowInTaskbar = owner == null;
            dialog.WindowStartupLocation = owner == null ? WindowStartupLocation.CenterScreen : WindowStartupLocation.CenterOwner;
            if (owner == null)
            {
                dialog.Title += " · NotchBase";
                dialog.ResizeMode = ResizeMode.CanMinimize;
            }
            dialog.Loaded += (_, _) => { presented = true; BringSettingsForward(dialog); };
            Prompt(dialog, owner);
        }

        Modal(() =>
        {
            if (Extensions.HasDraftSettings(id))
                Extensions.ConfigureDraft(id, (module, current) =>
                {
                    var form = new ModulePreferences(this, id, module, current);
                    ShowModuleSettings(form);
                    if (form.Saved) Extensions.SettingsChanged(id);
                });
            else if (Extensions.HasSettings(id)) CustomSettings(id, ShowModuleSettings);
            else ShowModuleSettings(new ModulePreferences(this, id));
            settingsWindow?.Refresh();
        });
        return presented;
    }

    public bool SupportsCompactNotices(string id) => id == Workspace.Timer || Extensions.SupportsCompactNotices(id);
    public string? SystemNotificationLabel(string id) => Extensions.SystemNotificationLabel(id);
    public bool HasCustomSettings(string id) => Extensions.HasSettings(id) || Extensions.SupportsCompactNotices(id);

    public ICompactNoticeTicket? PostNotice(string id, CompactNotice notice) =>
        !disposed && Workspace.Active(id) && Options.CompactNotices && Options.NoticeEnabled(id) &&
        SupportsCompactNotices(id) ? Notices.Post(notice, id) : null;

    private void CustomSettings(string id, Action<Window> present)
    {
        CheckBox? allow = null;
        if (SupportsCompactNotices(id))
        {
            allow = new CheckBox
            {
                Content = "允许紧凑通知", IsChecked = Options.NoticeEnabled(id), Margin = new Thickness(0, 0, 0, 16)
            };
            allow.Click += (_, _) =>
            {
                bool previous = Options.NoticeEnabled(id);
                Options.SetNoticeEnabled(id, allow.IsChecked == true);
                if (Commit()) return;
                Options.SetNoticeEnabled(id, previous);
                allow.IsChecked = previous;
            };
        }
        Extensions.Configure(id, present, allow);
    }

    public bool Commit()
    {
        if (!Save()) return false;
        ApplyChanges();
        return true;
    }

    private void ApplyChanges()
    {
        Panel.Session.Resize(Options.Pages);
        Extensions.Sync(Workspace);
        if (!Options.CompactNotices) Notices.Clear();
        else if (Notices.Current != null || Notices.Recent.Count > 0)
        {
            if (!Workspace.Active(Workspace.Timer)) Notices.Remove(Workspace.Timer);
            foreach (string id in Options.MutedNoticeModules) Notices.Remove(id);
        }
        if (started) Panel.PreferencesChanged();
    }

    public bool Save()
    {
        bool written = false;
        Guard(() => { disk.Save(Options); written = true; });
        return written;
    }

    // The legacy lists stay where the old version saved them. Probe filenames only
    // when the user views General settings and reveal a record in Explorer on request.
    private string? LegacyRecord =>
        new[] { "text-shelf.json", "file-shelf.json" }.Select(name => Path.Combine(disk.DirectoryPath, name))
            .FirstOrDefault(File.Exists);

    public bool HasLegacyRecords => LegacyRecord != null;
    public void ShowLegacyRecords()
    {
        if (LegacyRecord is { } path) Guard(() => Launch(path, reveal: true));
    }

    public bool ChangeModule(string id, bool? enabled)
    {
        if (Workspace.Find(id) == null) return false;
        var name = Workspace.Info(id).Title;
        if (enabled != true)
        {
            var warning = id switch
            {
                Workspace.Timer when Timer.Busy => "本轮计时将结束。",
                _ when IsPlugin(id) && enabled == null => "将删除已安装的模块和它的设置。原文件会保留，重新导入时需再次确认。",
                _ when Workspace.Cards.ContainsKey(id) && enabled == null => "将删除已安装的卡片。原文件会保留，可随时重新导入。",
                _ when enabled == null => "可从「已移除」重新添加，沿用原来的设置和页面。",
                _ => ""
            };
            if (Extensions.PendingWork(id) is { } pending)
                warning = pending + (enabled == null && warning.Length > 0 ? "\n" + warning : "");
            if ((enabled == null || warning.Length > 0) &&
                !Ask($"{(enabled == null ? "移除" : "停用")}「{name}」？", warning)) return false;
        }
        if (IsPlugin(id)) Extensions.Change(Workspace, id, enabled);
        else Workspace.Change(id, enabled, disk);
        if (id == Workspace.Timer && enabled != true) { alarm.Stop(); Timer.Cancel(); }
        ApplyChanges();
        return true;
    }

    public void Guard(Action work)
    {
        try { work(); }
        catch (Exception e) when (e is IOException or InvalidDataException or UnauthorizedAccessException or
                ArgumentException or System.ComponentModel.Win32Exception or InvalidOperationException or
                System.Runtime.InteropServices.ExternalException or NotSupportedException or System.Security.SecurityException)
        {
            Alert(e.Message);
        }
    }

    public void Modal(Action work) => WithDialog(() => Guard(work));

    // Keep the overlay out of the way of native pickers and editors, even when pinned.
    // Closing the outermost dialog restores the same session, including a settings preview.
    private void WithDialog(Action work)
    {
        modalDepth++;
        try
        {
            if (modalDepth == 1 && started && !disposed) Panel.Refresh();
            work();
        }
        finally
        {
            modalDepth--;
            if (!Busy && started && !disposed)
            {
                Panel.Session.ProtectResize(Native.Now);
                Panel.Refresh();
            }
        }
    }

    public bool Ask(string title, string details = "")
    {
        if (confirm != null) return confirm(title, details);
        bool confirmed = false;
        WithDialog(() =>
        {
            string text = details.Length == 0 ? title : title + "\n\n" + details;
            var answer = settingsWindow?.IsActive == true
                ? MessageBox.Show(settingsWindow, text, "NotchBase", MessageBoxButton.OKCancel, MessageBoxImage.Question, MessageBoxResult.Cancel)
                : MessageBox.Show(text, "NotchBase", MessageBoxButton.OKCancel, MessageBoxImage.Question, MessageBoxResult.Cancel);
            confirmed = answer == MessageBoxResult.OK;
        });
        return confirmed;
    }

    public void Notify(string message)
    {
        if (tray == null) return;
        tray.ShowBalloonTip(2400, "NotchBase", message, Forms.ToolTipIcon.Info);
    }

    public void Alert(string message)
    {
        if (testing) throw new InvalidOperationException(message);
        WithDialog(() => MessageBox.Show(message, "NotchBase", MessageBoxButton.OK, MessageBoxImage.Warning));
    }

    public bool CanExit()
    {
        if (canClose) return true;
        if (editor?.IsVisible == true) { editor.Activate(); return false; }
        if (Busy) return false;
        if (Extensions.PendingWork() is { } warning && !Ask("退出 NotchBase？", warning)) return false;
        if (Timer.Busy && !Ask("退出 NotchBase？", "本轮计时将结束。")) return false;
        return true;
    }

    public void Quit()
    {
        if (testing || !CanExit() || !Save() && !Ask("设置尚未保存，仍要退出吗？", "退出会丢失未保存的更改。点击「取消」可返回重试。")) return;
        canClose = true;
        Dispose();
        Application.Current.Shutdown();
    }

    public void Dispose()
    {
        if (disposed) return;
        disposed = true;
        alarm.Stop();
        if (!testing && started)
        {
            SystemEvents.PowerModeChanged -= OnPower;
            SystemEvents.SessionSwitch -= OnSessionSwitch;
        }
        if (tray != null) { tray.Visible = false; tray.Dispose(); }
        trayIcon?.Dispose();
        Panel.Dispose();
        Notices.Clear();
        Extensions.Dispose();
    }
}
