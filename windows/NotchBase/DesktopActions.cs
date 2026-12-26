using System;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using Microsoft.Win32;
using NotchBase.Core;

namespace NotchBase.Desktop;

internal static class ModuleFiles
{
    public const string Help = "请一次选择一个本机文件，支持 .notchmodule 和 .notchplugin。";
    public static bool Accepts(string path) => CardFile.IsCardPath(path) || PluginFile.IsPluginPath(path);
}

internal sealed partial class DesktopHost
{
    private ContextMenu? actions;

    private bool Prompt(Window window) => Prompt(window, settingsWindow?.IsActive == true ? settingsWindow : null);

    private bool Prompt(Window window, Window? owner)
    {
        if (editor?.IsVisible == true) { BringSettingsForward(editor); return false; }
        editor = window;
        try
        {
            if (owner != null) window.Owner = owner;
            return window.ShowDialog() == true;
        }
        finally { editor = null; }
    }

    public void ImportModule(string? path)
    {
        if (Busy || editor != null)
        {
            editor?.Activate();
            Notify("请先完成或取消当前操作，再导入模块。");
            return;
        }

        string? installed = null;
        string status = "已安装";
        Modal(() =>
        {
            if (path == null)
            {
                var dialog = new OpenFileDialog
                {
                    Title = "导入模块", DereferenceLinks = false,
                    Filter = "NotchBase 模块|*.notchmodule;*.notchplugin|共享卡片|*.notchmodule|Windows 原生模块|*.notchplugin"
                };
                if (dialog.ShowDialog() != true) return;
                path = dialog.FileName;
            }
            if (PluginFile.IsPluginPath(path))
            {
                if (SafeMode) throw new InvalidOperationException("安全模式下，原生模块已暂停。请正常启动 NotchBase 后再安装。");
                var review = Extensions.Preview(Workspace, path);
                var preview = new PluginReviewWindow(review, Options.Pages, Panel.Session.Page);
                if (!Prompt(preview) || review.Installed || !preview.Trusted) return;
                if (Extensions.PendingWork(review.Id) is { } pending &&
                    !Ask($"更新「{review.Title}」？", pending)) return;
                try { Extensions.Install(Workspace, review, preview.Page); }
                catch (Exception) when (review.InstallFailed)
                {
                    Prompt(new PluginReviewWindow(review));
                    return;
                }
                installed = review.Id;
                if (review.Restoring) status = "已恢复";
                else if (review.PreviousVersion == review.Version) status = "已重新安装";
                else if (review.PreviousVersion != null) status = "已更新";
            }
            else
            {
                if (!CardFile.IsCardPath(path)) throw new InvalidDataException(ModuleFiles.Help);
                var review = Workspace.Preview(CardFile.Read(path));
                var preview = new CardReviewWindow(review, Options.Pages, Panel.Session.Page);
                if (!Prompt(preview) || review.Installed) return;
                Workspace.Install(review, disk, preview.Page);
                installed = review.Card.ModuleId;
                if (review.Previous != null) status = "已更新";
            }
            ApplyChanges();
        });

        if (installed == null) return;
        if (VisibleSettings is { } window)
        {
            window.Activate();
            window.ShowImported(installed, status);
            return;
        }
        settingsWindow?.Refresh();
        if (Workspace.Active(installed) && !Panel.Session.Pinned)
        {
            RevealModule(installed);
            Panel.Feedback($"{status}模块");
        }
        else Notify($"{status}「{Workspace.Info(installed).Title}」");
    }

    public void RevealModule(string id)
    {
        if (!Workspace.Active(id)) return;
        if (PreviewPage != null)
        {
            EndPreview();
            PreviewChanged();
        }
        Panel.Reveal(id);
    }

    public void InspectPlugin(string id)
    {
        if (Extensions.InstalledPlugin(id) is { } plugin)
            Modal(() => Prompt(new PluginReviewWindow(plugin)));
    }

    public void ExportCard(string id)
    {
        if (!Workspace.Cards.TryGetValue(id, out var card)) return;
        Modal(() =>
        {
            var picker = new SaveFileDialog
            {
                Title = "导出卡片副本", FileName = card.Id + ".notchmodule",
                AddExtension = true, DefaultExt = ".notchmodule", Filter = "NotchBase 共享卡片|*.notchmodule"
            };
            if (picker.ShowDialog() != true) return;
            var data = CardFile.Encode(card);
            File.WriteAllBytes(picker.FileName, data);
        });
    }

    public void Choose(bool folder)
    {
        Modal(() =>
        {
            string[] items;
            if (folder)
            {
                var selector = new OpenFolderDialog { Title = "选择文件夹", Multiselect = true };
                if (selector.ShowDialog() != true) return;
                items = selector.FolderNames;
            }
            else
            {
                var selector = new OpenFileDialog
                {
                    Multiselect = true, CheckFileExists = true, DereferenceLinks = false,
                    Title = "添加应用或文件"
                };
                if (selector.ShowDialog() != true) return;
                items = selector.FileNames;
            }
            if (!items.All(LocalPaths.ValidPath)) throw new InvalidDataException("请选择本机文件或文件夹。");
            Options.Shortcuts = items.Concat(Options.Shortcuts).Distinct(LocalPaths.PathComparer).ToList();
            Save();
            Panel.ResetShortcuts();
        });
    }

    public void EditTime()
    {
        Modal(() =>
        {
            if (Timer.Status is TimerStatus.Finished or TimerStatus.Running) return;
            var dialog = new TimeEditorWindow(Timer);
            if (!Prompt(dialog)) return;
            Timer.SetSeconds(dialog.Seconds);
            Panel.Refresh();
        });
    }

    public void Copy(string text)
    {
        Guard(() =>
        {
            var content = new DataObject(DataFormats.UnicodeText, text);
            Clipboard.SetDataObject(content, true);
            Panel.Feedback("已复制");
        });
    }

    internal static void Launch(string path, bool reveal = false)
    {
        if (!File.Exists(path) && !Directory.Exists(path)) throw new FileNotFoundException("找不到此入口指向的文件或文件夹，请检查路径。");
        if (reveal)
        {
            var args = new ProcessStartInfo(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Windows), "explorer.exe"))
            {
                UseShellExecute = false
            };
            args.ArgumentList.Add("/select,");
            args.ArgumentList.Add(path);
            Process.Start(args)?.Dispose();
        }
        else Process.Start(new ProcessStartInfo(path) { UseShellExecute = true })?.Dispose();
    }

    internal static void OpenLink(string target)
    {
        if (!CardFile.IsWebLink(target)) throw new InvalidDataException("请核对网页地址。");
        Process.Start(new ProcessStartInfo(target) { UseShellExecute = true })?.Dispose();
    }

    public void Terminal(string path)
    {
        var folder = Directory.Exists(path) ? path : File.Exists(path) ? Path.GetDirectoryName(path) : null;
        if (folder == null || !Directory.Exists(folder)) throw new DirectoryNotFoundException("找不到文件夹，请检查入口指向的路径。");
        string wt = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Microsoft", "WindowsApps", "wt.exe");
        string shell = Options.Terminal == "auto" ? File.Exists(wt) ? "wt" : "powershell" : Options.Terminal;
        string exe = shell switch
        {
            "wt" when File.Exists(wt) => wt,
            "wt" => throw new FileNotFoundException("找不到 Windows Terminal。请在「常用入口」设置中选择其他终端。"),
            "cmd" => Path.Combine(Environment.SystemDirectory, "cmd.exe"),
            _ => Path.Combine(Environment.SystemDirectory, "WindowsPowerShell", "v1.0", "powershell.exe")
        };
        var start = new ProcessStartInfo(exe) { UseShellExecute = false, WorkingDirectory = folder };
        // No shell command strings. Even project names with semicolons and spaces are just the working directory.
        if (shell == "wt") { start.ArgumentList.Add("-d"); start.ArgumentList.Add("."); }
        Process.Start(start)?.Dispose();
    }

    private MenuItem ActionItem(string title, Action action)
    {
        var item = new MenuItem { Header = title.Replace("_", "__"), Padding = new Thickness(8, 4, 12, 4) };
        item.Click += (_, _) => Guard(action);
        return item;
    }

    public void OpenActions()
    {
        if (actions is { IsOpen: true }) { actions.IsOpen = false; return; }
        var menu = new ContextMenu { Placement = PlacementMode.MousePoint, MinWidth = 210, FontSize = 13 };
        menu.Items.Add(ActionItem(Panel.Session.Expanded ? "收起面板" : "展开面板", TogglePanel));
        menu.Items.Add(ActionItem("模块与页面…", OpenSettings));
        menu.Items.Add(new Separator());
        if (Workspace.Active(Workspace.Timer))
        {
            string label = Timer.Status switch
            {
                TimerStatus.Running => "暂停", TimerStatus.Paused => "继续",
                TimerStatus.Finished => "再来一轮", _ => "开始"
            };
            menu.Items.Add(ActionItem(label + Timer.Phase, () =>
            {
                if (Timer.Status == TimerStatus.Running) Timer.Pause();
                else { if (Timer.Status == TimerStatus.Finished) Timer.Reset(); Timer.Start(); }
                RefreshTimer();
            }));
        }
        if (Workspace.Active(Workspace.Links))
        {
            var links = new MenuItem { Header = "常用入口" };
            if (Options.ShortcutActions)
                foreach (var path in Options.Shortcuts.Take(6))
                    links.Items.Add(ActionItem(Path.GetFileName(path) is { Length: > 0 } name ? name : path, () => Launch(path)));
            links.Items.Add(ActionItem("添加应用或文件…", () => Choose(false)));
            links.Items.Add(ActionItem("添加文件夹…", () => Choose(true)));
            menu.Items.Add(links);
        }
        foreach (var (source, choices, extended, direct) in Extensions.ActionGroups())
        {
            if (direct)
            {
                menu.Items.Add(ActionItem(choices[0].Title, choices[0].Invoke));
                continue;
            }
            var group = new MenuItem { Header = (extended ? "" : "模块  ·  ") + source.Replace("_", "__") };
            foreach (var choice in choices)
                group.Items.Add(ActionItem(choice.Title, choice.Invoke));
            menu.Items.Add(group);
        }
        var show = new MenuItem { Header = "在面板中显示" };
        foreach (var module in Workspace.Modules.Where(m => m.Active).OrderBy(m => m.Page))
            show.Items.Add(ActionItem($"第 {module.Page + 1} 页    {Workspace.Info(module.Id).Title}", () => RevealModule(module.Id)));
        if (show.HasItems) menu.Items.Add(show);
        if (menu.Items[^1] is not Separator) menu.Items.Add(new Separator());
        menu.Items.Add(ActionItem("导入模块…", () => ImportModule(null)));
        menu.Items.Add(ActionItem("退出 NotchBase", Quit));
        actions = menu;
        Panel.HoldMenu(menu);
        void RetireMenu() => menu.IsOpen = false;
        Extensions.ActionsRetired += RetireMenu;
        menu.Closed += (_, _) =>
        {
            Extensions.ActionsRetired -= RetireMenu;
            if (actions == menu) actions = null;
        };
        menu.IsOpen = true;
    }
}
