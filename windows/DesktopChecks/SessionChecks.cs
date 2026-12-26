using System;
using System.IO;
using System.Linq;
using System.Text.Json.Nodes;
using System.Windows.Controls;
using NotchBase.Core;
using NotchBase.SDK;
using static NotchBase.Desktop.Program;

namespace NotchBase.Desktop;

internal static class SessionChecks
{
    internal static void Run(string folder)
    {
        const string id = "org.example.session";
        var file = Path.GetFullPath($"build/windows/plugins/{id}-1.0.0.notchplugin");
        var store = new StateStore(folder);
        long now = 0;
        string? sent = null, warning = null;
        int reminders = 0;
        bool allowDiscard = false;
        using var host = new DesktopHost(store, testing: true, milliseconds: () => now,
            systemNotification: text => { sent = text; reminders++; },
            confirm: (_, text) => { warning = text; return allowDiscard; });
        host.Options.ReduceMotion = true;
        host.Start(false);
        var old = JsonNode.Parse(File.ReadAllBytes(file))!.AsObject();
        old["minimumHostVersion"] = "2.9.0";
        try { PluginFile.Parse(System.Text.Json.JsonSerializer.SerializeToUtf8Bytes(old)); throw new Exception("minimum not enforced"); }
        catch (InvalidDataException error) when (error.Message.Contains("2.10.0")) { }
        var preview = host.Extensions.Preview(host.Workspace, file);
        Require(preview.MinimumHostVersion == "2.10.0" && !host.IsPlugin(id), "inspect session before trust");
        host.Extensions.Install(host.Workspace, preview);
        var menu = ModuleActionChecks.OpenMenu(host);
        var task = menu.Items.OfType<MenuItem>().Single(item => Equals(item.Header, "任务演练"));
        Require(task.Items.OfType<MenuItem>().Select(item => item.Header).SequenceEqual(
            ["任务 1", "任务 2", "任务 3", "任务 4", "任务 5", "任务 6", "启动任务", "取消任务"]),
            "six choices and both commands fit in the installed example");
        menu.IsOpen = false;
        Pump();
        var actions = host.Extensions.ActionGroups().Single(g => g.Source == "任务演练").Choices;
        actions[5].Invoke();
        actions[6].Invoke();
        Pump();
        Require(store.Load().ExtensionLists[id]["recent"].SequenceEqual(["任务 6"]) &&
            OverlayChecks.FindButton(host.Panel.Surface, "查看任务演练") != null &&
            SettingsChecks.Find<TextBlock>(host.Panel.Surface).Any(t => t.Text == "▲ 92%") &&
            SettingsChecks.Find<TextBlock>(host.Panel.Surface).Any(t => t.Text.Contains("48%")),
            "one automatically selected button presents both colored readings");
        Snapshot(host.Panel.Surface, "session-readings.png");
        host.Options.IslandModules = [Workspace.Monitor, id];
        host.Commit();
        Pump();
        Require(OverlayChecks.FindButton(host.Panel.Surface, "查看任务演练")?.ActualWidth == 104 &&
            OverlayChecks.FindButton(host.Panel.Surface, "查看CPU 与内存") != null,
            "manual paired selection stays in control during a task");
        Require(!host.ChangeModule(id, false) && warning == "当前任务将中断。" && !host.CanExit() &&
            warning!.Contains("当前任务将中断。") && host.Workspace.Active(id), "cancel keeps the current task");
        host.SetSessionLocked(true);
        now = 15000;
        host.SetSessionLocked(false);
        host.Extensions.Resume();
        Require(host.Notices.Current is { IsSummary: true } && host.Notices.Recent is [{ Source: id, Message: "任务 6 完成" }]
            && sent == null && host.CanExit(), "hidden deadline completes once before the return summary, system switch initially off");
        void Edit(bool save)
        {
            SettingsChecks.CheckEditor(host.Panel, null, "任务演练", () => host.Configure(id), dialog =>
            {
                var settings = (ModulePreferences)dialog;
                var details = SettingsChecks.Find<CheckBox>(settings)
                    .Single(box => System.Windows.Automation.AutomationProperties.GetName(box) == "显示第二个读数");
                Require(details.IsChecked == true, "draft starts from the saved settings");
                details.IsChecked = false;
                Control<CheckBox>(settings, "ModuleNotices")!.IsChecked = false;
                Control<CheckBox>(settings, "ModuleSystemNotifications")!.IsChecked = true;
                Require(!host.Options.SystemNotificationEnabled(id) && host.Options.NoticeEnabled(id),
                    "draft switches stay private until saved");
                if (save) settings.Save.RaiseEvent(new System.Windows.RoutedEventArgs(Button.ClickEvent));
            });
        }
        Edit(false);
        Require(!store.Load().SystemNotificationEnabled(id), "cancel discards a settings draft");
        Edit(true);
        Require(store.Load().SystemNotificationEnabled(id) && !host.Options.NoticeEnabled(id) &&
            host.Options.ExtensionData[id]["showReading"] == "no", "save applies all draft fields and host switches");
        actions[6].Invoke();
        now += 15000;
        host.Extensions.Resume();
        host.Extensions.Resume();
        Require(reminders == 1 && sent == "任务 6 完成" && host.Notices.Recent.Count == 0,
            "system reminders are independent from the compact result switch");
        Require(host.ChangeModule(id, false), "finished sessions can be disabled");
        actions[6].Invoke();
        now += 16000;
        host.Extensions.Resume();
        Require(reminders == 1 && host.CanExit(), "a retired menu cannot restart an inactive module");
        Require(host.ChangeModule(id, true), "enable a new session after retirement");
        var session = (IModuleWithPendingWork)host.Extensions.LayoutProvider(id)!;
        host.Extensions.ActionGroups().Single(g => g.Source == "任务演练").Choices.Single(a => a.Id == "start").Invoke();
        Require(session.PendingWorkWarning != null, "the active task has a deadline");
        allowDiscard = true;
        Require(host.ChangeModule(id, false) && session.PendingWorkWarning == null,
            "confirmed deactivation clears pending work on the original instance");
        now += 16000;
        host.Extensions.Resume();
        Require(reminders == 1 && host.Notices.Recent.Count == 0, "an interrupted task cannot report completion");
        Console.WriteLine("PASS independent session actions, automatic indicator, pending work and return deadlines");
    }
}
