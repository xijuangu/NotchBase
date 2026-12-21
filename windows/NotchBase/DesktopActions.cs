using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using System.Windows.Threading;
using Microsoft.Win32;
using NotchBase.Core;

namespace NotchBase.Desktop;

internal sealed partial class DesktopHost
{
    private ContextMenu? actions;

    private bool Prompt(Window window)
    {
        if (editor?.IsVisible == true) { editor.Activate(); return false; }
        editor = window;
        if (settingsWindow?.IsActive == true) window.Owner = settingsWindow;
        try { return window.ShowDialog() == true; }
        finally { editor = null; }
    }

    public void ImportCard(string? path)
    {
        if (Busy || editor != null)
        {
            editor?.Activate();
            Notify("请先处理当前窗口，再打开另一张卡片。");
            return;
        }
        Modal(() =>
        {
            if (path == null)
            {
                var dialog = new OpenFileDialog { Title = "选择共享卡片", Filter = "NotchBase 共享卡片|*.notchmodule" };
                if (dialog.ShowDialog() != true) return;
                path = dialog.FileName;
            }
            var request = Workspace.Preview(CardFile.Read(path));
            if (!Prompt(new CardReviewWindow(request)) || request.Installed) return;
            Workspace.Install(request, disk);
            ApplyChanges();
            settingsWindow?.Refresh();
            var entry = Workspace.Find(request.Card.ModuleId)!;
            if (entry.Active && !Panel.Session.Pinned) Panel.Open(entry.Page, 3000);
            else Notify($"已{(request.Previous == null ? "安装" : "更新")}「{request.Card.Title}」");
        });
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

    public void Choose(bool shortcuts, bool folder)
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
                    Multiselect = true, CheckFileExists = true, DereferenceLinks = !shortcuts,
                    Title = shortcuts ? "添加应用或文件" : "选择文件"
                };
                if (selector.ShowDialog() != true) return;
                items = selector.FileNames;
            }
            if (!items.All(Shelves.ValidPath)) throw new InvalidDataException("请选择本机文件或文件夹。");
            if (shortcuts)
            {
                Options.Shortcuts = items.Concat(Options.Shortcuts).Distinct(Shelves.PathComparer).ToList();
                Save();
                Panel.ResetList(Workspace.Links);
            }
            else
            {
                Shelves.AddFiles(items);
                Panel.ResetList(Workspace.Files);
            }
        });
    }

    public void EditText(string? item = null)
    {
        Modal(() =>
        {
            var dialog = new TextEditorWindow(item) { SaveText = value => Shelves.PutText(value, item) };
            if (Prompt(dialog)) Panel.ResetList(Workspace.Text);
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

    public void Copy(string text, bool fromShelf = false)
    {
        Guard(() =>
        {
            var content = new DataObject(DataFormats.UnicodeText, text);
            Clipboard.SetDataObject(content, true);
            if (fromShelf && Shelves.CanUndo)
            {
                Shelves.ForgetUndo();
                Panel.Refresh();
            }
            Panel.Feedback("已复制");
        });
    }

    internal static void Launch(string path, bool reveal = false)
    {
        if (!File.Exists(path) && !Directory.Exists(path)) throw new FileNotFoundException("找不到原件，请检查文件位置。");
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
        if (folder == null || !Directory.Exists(folder)) throw new DirectoryNotFoundException("找不到项目文件夹，请检查原件位置。");
        string wt = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Microsoft", "WindowsApps", "wt.exe");
        string shell = Options.Terminal == "auto" ? File.Exists(wt) ? "wt" : "powershell" : Options.Terminal;
        string exe = shell switch
        {
            "wt" when File.Exists(wt) => wt,
            "wt" => throw new FileNotFoundException("请检查 Windows Terminal，或在常用入口设置中选用其他终端。"),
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
        if (Workspace.Active(Workspace.Files)) menu.Items.Add(ActionItem("添加文件…", () => Choose(false, false)));
        if (Workspace.Active(Workspace.Text)) menu.Items.Add(ActionItem("新建文字…", () => EditText()));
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
            links.Items.Add(ActionItem("添加入口…", () => Choose(true, false)));
            links.Items.Add(ActionItem("添加文件夹…", () => Choose(true, true)));
            menu.Items.Add(links);
        }
        var show = new MenuItem { Header = "在面板中显示" };
        foreach (var module in Workspace.Modules.Where(m => m.Active).OrderBy(m => m.Page))
            show.Items.Add(ActionItem($"第 {module.Page + 1} 页    {Workspace.Info(module.Id).Title}", () => Panel.Open(module.Page, 3500)));
        if (show.HasItems) menu.Items.Add(show);
        menu.Items.Add(new Separator());
        menu.Items.Add(ActionItem("导入共享卡片…", () => ImportCard(null)));
        menu.Items.Add(ActionItem("退出 NotchBase", Quit));
        actions = menu;
        Panel.HoldMenu(menu);
        menu.Closed += (_, _) => { if (actions == menu) actions = null; };
        menu.IsOpen = true;
    }
}
