using System;
using System.IO;
using System.Linq;
using System.Text.Json;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Threading;
using NotchBase.Core;
using static NotchBase.Desktop.Program;

namespace NotchBase.Desktop;

internal static partial class PluginChecks
{
    // Exercise the same review window and signed approval store as any other author.
    private static void BundledPackage(string folder, string id)
    {
        Directory.CreateDirectory(folder);
        string path = Path.GetFullPath($"build/windows/plugins/{id}-1.0.0.notchplugin");
        var package = PluginFile.Read(path);
        var info = package.Info;
        Require(info.Id == id && info.Version == "1.0.0" && info.MinimumHostVersion == "2.10.0", "kit package " + id);
        string upgrade = Path.Combine(folder, id + "-1.0.1.notchplugin");
        using (var source = package.OpenPayload())
        using (var dll = new MemoryStream())
        {
            source.CopyTo(dll);
            File.WriteAllBytes(upgrade, PluginFile.Pack(dll.ToArray(), info.Author, "1.0.1",
                info.MinimumHostVersion, PluginFile.CapabilityNames(info.Capabilities)));
        }

        var paths = Enumerable.Range(1, 7).Select(n => @$"C:\旧资料\项目 {n}.txt").ToArray();
        string previous = id["dev.notchbase.".Length..];
        string[] others = ["system-monitor", "focus-timer", "quick-access"];
        var order = others.Where(name => name != previous).ToList();
        order.Insert(1, previous);
        File.WriteAllBytes(Path.Combine(folder, "settings.json"), JsonSerializer.SerializeToUtf8Bytes(new
        {
            Pages = 4, LastPage = 1, RememberPage = true, Island = true, ReduceMotion = true,
            SampleSeconds = 10, ShowCores = false, FocusSeconds = 83, RestSeconds = 47,
            TimerSystemNotifications = true, ShortcutCount = 5, Shortcuts = paths, ShortcutFolders = false,
            Order = order.Select((name, page) => new { Id = name, Page = page }),
            IslandModules = new[] { previous, order[0] }
        }));
        var disk = new StateStore(folder);
        string peer = "dev.notchbase." + order[0];
        var (key, legacy, reset) = id switch
        {
            Workspace.Monitor => ("SampleSeconds", "10", "2"),
            Workspace.Timer => ("FocusSeconds", "83", "1500"),
            _ => ("ShortcutCount", "5", "3")
        };
        bool allow = true;
        string? question = null;
        using (var app = new DesktopHost(disk, testing: true, confirm: (_, details) => { question = details; return allow; }))
        {
            app.Start(false);
            Pump();
            var workspace = app.Workspace;
            Require(workspace.Active(id) && !app.IsPlugin(id) && app.Extensions.HasDraftSettings(id) &&
                app.LayoutProvider(id) != null && app.Options.ExtensionData[id][key] == legacy &&
                OverlayChecks.FindButton(app.Panel.Surface, "查看" + info.Title) != null,
                "a local module reads its original settings and pinned view");
            bool blocked = false;
            try { _ = app.Extensions.Preview(workspace, path); }
            catch (InvalidDataException error) { blocked = error.Message.Contains("随附版"); }
            Require(blocked, "no silent replacement of an enabled bundle");
            Require(app.ChangeModule(id, false), "disable the bundled source");
            Pump();
            Require(!workspace.Active(id) && app.LayoutProvider(id) == null &&
                app.Options.IslandModules.SequenceEqual([id, peer]) &&
                OverlayChecks.FindButton(app.Panel.Surface, "查看" + info.Title) == null,
                "a disabled slot retains the user's compact selection without running");
            Require(app.ChangeModule(id, true) && app.ChangeModule(id, null), "remove before switching source");
            app.OpenSettings();
            var settings = app.VisibleSettings ?? throw new InvalidOperationException("Missing module settings");
            try
            {
                Pump();
                Review(() => app.ImportModule(path), window =>
                {
                    Require(!window.Trusted && !app.IsPlugin(id), "new source requires consent");
                    Click(Control<Button>(window, "DismissPlugin")!);
                });
                Require(!app.IsPlugin(id) && workspace.CanImportBundle(id) && app.Options.ExtensionData[id][key] == legacy,
                    "cancellation changes neither source nor settings");
                Review(() => app.ImportModule(path), window =>
                {
                    Control<ComboBox>(window, "ImportPage")!.SelectedIndex = 3;
                    Approve(window, "安装并启用");
                });
                Require(app.IsPlugin(id) && workspace.Find(id) is { Imported: true, Active: true, Page: 3 } &&
                    app.LayoutProvider(id) != null && app.Options.ExtensionData[id][key] == legacy &&
                    app.Extensions.Preview(workspace, path).Installed && workspace.Modules.Count(m => m.Id == id) == 1,
                    "a reviewed copy reuses the saved settings and the chosen page exactly once");
                var active = app.LayoutProvider(id);
                RestoreDefaults(app, id);
                Require(disk.Load().ExtensionData[id][key] == reset, "independent settings are committed through a draft");
                workspace.Assign(id, 2);
                Require(app.Commit(), "move the independent copy");
                if (id == Workspace.Timer)
                {
                    var command = app.Extensions.ActionGroups().Single(g => g.Source == info.Title);
                    Require(command.Direct && command.Choices.Single().Title == "开始专注", "direct timer command");
                    command.Choices.Single().Invoke();
                    Pump();
                    allow = false;
                    Require(!app.ChangeModule(id, false) && !app.CanExit() && question == "本轮计时将结束。" &&
                        app.Extensions.PendingWork(id) == question, "cancel preserves an active imported timer");
                    Review(() => app.ImportModule(upgrade), window => Approve(window, "确认更新"));
                    Require(app.Extensions.InstalledPlugin(id)?.Version == "1.0.0" && app.LayoutProvider(id) == active,
                        "canceling loss of work keeps the original version and its running timer");
                    allow = true;
                }
                else if (id == Workspace.Links)
                {
                    CheckShortcutMenu(app);
                    Require(app.ChangeModule(id, false), "disable before upgrade");
                }
                Review(() => app.ImportModule(upgrade), window => Approve(window, "确认更新"));
                Require(app.Extensions.InstalledPlugin(id)?.Version == "1.0.1" &&
                    workspace.Find(id) is { Page: 2, Imported: true } && workspace.Active(id) == (id != Workspace.Links) &&
                    app.LayoutProvider(id) != active && app.Options.ExtensionData[id][key] == reset,
                    "an update preserves the choice of page, enablement and independent settings");
                if (id == Workspace.Links) Require(app.ChangeModule(id, true), "activate the previously disabled upgrade");
                Require(app.LayoutProvider(id) != null && app.Extensions.PendingWork(id) == null,
                    "no retired view or running work remains after replacement");
            }
            finally { settings.Close(); }
        }
        using (var safe = new DesktopHost(disk, testing: true, safeMode: true))
        {
            safe.Start(false);
            Pump();
            Require(safe.IsPlugin(id) && safe.Workspace.Active(id) && safe.LayoutProvider(id) == null &&
                safe.LayoutProvider(peer) != null && !safe.Extensions.HasSettings("dev.notchbase.ai-quota") &&
                safe.Extensions.ActionGroups().All(group => group.Source != info.Title),
                "safe mode pauses a same-ID package without falling through to the local source");
        }
        using (var next = new DesktopHost(disk, testing: true, confirm: (_, _) => true))
        {
            next.Start(false);
            Pump();
            Require(next.IsPlugin(id) && next.LayoutProvider(id) != null && next.Options.ExtensionData[id][key] == reset &&
                next.Workspace.Find(id) is { Page: 2, Imported: true, Active: true }, "the approved upgrade survives restart");
            Require(next.ChangeModule(id, null), "remove approved native module");
            var options = disk.Load();
            Require(!next.IsPlugin(id) && !options.Plugins.ContainsKey(id) && options.Order[1] is
                { Imported: false, Removed: true, Page: 1 } slot && slot.Id == id && options.ExtensionData[id][key] == legacy &&
                options.ExtensionLists[Workspace.Links]["Shortcuts"].SequenceEqual(paths) &&
                options.SystemNotificationEnabled(Workspace.Timer) && options.IslandModules.SequenceEqual([id, peer]) &&
                !options.SavedBundles.ContainsKey(id), "restore the original bundle profile without automatic activation");
        }
        using var restored = new DesktopHost(disk, testing: true);
        restored.Start(false);
        Require(restored.LayoutProvider(id) == null && restored.Workspace.CanImportBundle(id) &&
            restored.ChangeModule(id, true), "a restart cannot reactivate a removed bundle");
        Pump();
        Require(restored.LayoutProvider(id) != null && !restored.IsPlugin(id) &&
            restored.Workspace.Modules.Count(m => m.Id == id) == 1 &&
            OverlayChecks.FindButton(restored.Panel.Surface, "查看" + info.Title) != null,
            "explicit restoration recovers the original pinned source");
        Console.WriteLine("PASS old profile, import, update, safe mode, removal and restoration " + id);
    }

    private static void RestoreDefaults(DesktopHost host, string id)
    {
        bool saved = false;
        Dispatcher.CurrentDispatcher.InvokeAsync(() =>
        {
            var form = Application.Current.Windows.OfType<ModulePreferences>().SingleOrDefault(w => w.IsVisible);
            if (form == null) return;
            try
            {
                Click(form.Reset);
                Click(form.Save);
                saved = form.Saved;
            }
            finally { if (form.IsVisible) form.Close(); }
        }, DispatcherPriority.Background);
        host.Configure(id);
        Pump();
        Require(saved, "save public settings from the independent package");
    }

    private static void CheckShortcutMenu(DesktopHost app)
    {
        var menu = ModuleActionChecks.OpenMenu(app);
        try
        {
            var group = menu.Items.OfType<MenuItem>().Single(item => Equals(item.Header, "常用入口"));
            var titles = group.Items.OfType<MenuItem>().Select(item => item.Header);
            Require(titles.SequenceEqual(["项目 1.txt", "项目 2.txt", "项目 3.txt", "项目 4.txt", "项目 5.txt",
                "项目 6.txt", "添加应用或文件…", "添加文件夹…"]), "six saved entries and both pickers in the tray menu");
        }
        finally { menu.IsOpen = false; Pump(); }
    }
}
