using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Media;
using NotchBase.Core;
using static NotchBase.Desktop.PanelUi;

namespace NotchBase.Desktop;

internal sealed partial class IslandWindow
{
    private static string FileName(string path)
    {
        var name = Path.GetFileName(Path.TrimEndingDirectorySeparator(path));
        return name.Length == 0 ? path : name;
    }

    private void ShowOptions(Button anchor, params (string Title, Action Click)[] items)
    {
        var menu = new ContextMenu { PlacementTarget = anchor, Placement = PlacementMode.Bottom, MinWidth = 155 };
        foreach (var (title, click) in items)
        {
            if (title.Length == 0) continue;
            var item = new MenuItem { Header = title, Padding = new Thickness(6, 4, 8, 4) };
            item.Click += (_, _) => host.Guard(click);
            menu.Items.Add(item);
        }
        HoldMenu(menu);
        menu.IsOpen = true;
    }

    private Button MenuButton(string glyph, string title, params (string Title, Action Click)[] items)
    {
        Button? tap = null;
        tap = Tap(Glyph(glyph, 14, Soft), title, () => ShowOptions(tap!, items), 26, 26, Brushes.Transparent);
        return tap;
    }

    private void SelectFiles(bool shortcuts)
    {
        var menu = new ContextMenu { Placement = PlacementMode.MousePoint };
        foreach (bool folder in new[] { false, true })
        {
            var item = new MenuItem
            {
                Header = folder ? "选择文件夹…" : shortcuts ? "选择应用或文件…" : "选择文件…"
            };
            item.Click += (_, _) => host.Choose(shortcuts, folder);
            menu.Items.Add(item);
        }
        HoldMenu(menu);
        menu.IsOpen = true;
    }

    private FrameworkElement ShelfView(string id, IReadOnlyList<string> items)
    {
        bool files = id == Workspace.Files, links = id == Workspace.Links;
        int per = links ? Options.ShortcutCount : 3;
        int pageCount = Math.Max(1, (items.Count + per - 1) / per);
        int page = pages[id] = Math.Clamp(pages.GetValueOrDefault(id), 0, pageCount - 1);
        int first = page * per;
        var rows = Stack();
        void Add()
        {
            if (files || links) SelectFiles(links);
            else host.EditText();
        }
        if (items.Count == 0)
        {
            var empty = id switch
            {
                Workspace.Files => Empty("\uE896", "拖入文件或文件夹",
                    Options.RestoreFiles ? "路径保存在本机，下次打开时恢复" : "只暂存路径，退出时清空", "选择文件", Add),
                Workspace.Text => Empty("\uE8C8", "拖入选中的文字",
                    Options.RestoreText ? "原文保存在本机，下次打开时恢复" : "停用或退出时清空", "新建", Add),
                _ => Empty("\uE734", "添加常用入口", "应用、文件或项目文件夹", "添加", Add)
            };
            rows.Children.Add(empty);
            if (id == Workspace.Text && Shelf.CanUndo) rows.Children.Add(UndoButton().Gap(0, 5));
            return rows;
        }

        // Round the same row boxes and margins at every DPI, including the last page.
        // A single MinHeight rounds the sum differently from a stack of actual rows.
        int slots = Math.Min(items.Count, per);
        int rowHeight = files && !Options.FileFolders || links && !Options.ShortcutFolders ? 34 : 42;
        for (int i = first; i < first + slots; i++)
        {
            var row = i >= items.Count ? new Border { IsHitTestVisible = false } :
                files || links ? PathRow(items[i], i, links) : TextRow(items[i]);
            row.Height = rowHeight;
            if (i != first) row.Margin = new Thickness(0, 5, 0, 0);
            rows.Children.Add(row);
        }
        var left = Inline(Tool("\uE710", links ? "添加入口" : files ? "选择文件" : "新建文字", Add, false, 25),
            Caption($"{items.Count} 项", 11, Muted, true).Gap(6));
        if (files && items.Count > 1)
        {
            var all = Tap("拖出全部", "按住这里拖出全部文件", () => Feedback("按住拖出"), height: 25);
            DragHandle(all, () => Shelf.Paths.ToArray());
            left.Children.Add(all.Gap(10));
        }
        if (id == Workspace.Text && Shelf.CanUndo) left.Children.Add(UndoButton().Gap(8));
        var right = Inline();
        if (!links)
        {
            var clear = Tap(Glyph("\uE74D", 13, Muted), "清空列表", () => host.Guard(() =>
            {
                if (!host.Ask(files ? "清空文件列表？" : "清空全部暂存文字？",
                    files ? "文件和文件夹原件会保留。" : "将同时清理本机保存的暂存文字。")) return;
                Shelf.Clear(id);
                Refresh();
            }), 24, 24, Brushes.Transparent);
            right.Children.Add(clear.Gap(0, 0, pageCount > 1 ? 10 : 0));
        }
        if (pageCount > 1)
        {
            void Next(int delta)
            {
                if (id == Workspace.Text) Shelf.ForgetUndo();
                pages[id] = (page + pageCount + delta) % pageCount;
                Session.ProtectResize(Native.Now);
                Refresh();
            }
            right.Children.Add(Tool("\uE76B", "上一页", () => Next(-1), false, 25));
            right.Children.Add(Caption($"{page + 1} / {pageCount}", 11, Ink, true).Gap(7, 0, 7));
            right.Children.Add(Tool("\uE76C", "下一页", () => Next(1), false, 25));
        }
        return Stack(rows, Line(left, null, right).Gap(0, 8));
    }

    private FrameworkElement PathRow(string path, int index, bool shortcut)
    {
        string name = FileName(path);
        bool review = !shortcut && Shelf.NeedsReselection(path);
        bool detail = shortcut ? Options.ShortcutFolders : Options.FileFolders;
        var label = Stack(Caption(review && !detail ? $"请重选 · {name}" : name, 12.5,
            review && !detail ? Accent : Ink, true));
        label.VerticalAlignment = VerticalAlignment.Center;
        string parent = Path.GetDirectoryName(path) ?? path;
        if (detail)
        {
            var hint = Caption(review ? "旧版路径，请重新选择原件" : FileName(parent), 11, review ? Accent : Muted);
            hint.ToolTip = parent;
            label.Children.Add(hint);
        }
        var icon = Path.GetExtension(name).ToLowerInvariant() switch
        {
            ".exe" or ".lnk" or ".appref-ms" => "\uE71D",
            ".jpg" or ".png" or ".gif" or ".webp" or ".jpeg" => "\uEB9F",
            ".zip" or ".7z" => "\uF012",
            "" => "\uE8B7",
            _ => "\uE8A5"
        };
        var box = Block(Paint(0x303030), 7, Glyph(icon, 14, Accent));
        box.Width = box.Height = 27;
        box.VerticalAlignment = VerticalAlignment.Center;
        int height = detail ? 42 : 34;
        var open = Tap(Line(label, box.Gap(7, 0, 9)), review ? $"旧版路径，请重新选择原件 · {name}" : name,
            () => { if (review) SelectFiles(false); else host.Guard(() => DesktopHost.Launch(path, reveal: !shortcut)); },
            height: height, fill: Brushes.Transparent, radius: 9);
        open.Padding = new Thickness(0);
        open.HorizontalContentAlignment = HorizontalAlignment.Stretch;
        open.ToolTip = review ? "旧版路径可能不完整，点按重新选择原件" : shortcut ? path : "按住拖出  ·  点按显示原件";
        AutomationProperties.SetAutomationId(open, (shortcut ? "Shortcut-" : "FileShelfItem-") + index);
        if (!shortcut) DragHandle(open, () => [path]);
        void Remove()
        {
            if (shortcut) { Options.Shortcuts.Remove(path); host.Save(); }
            else Shelf.RemoveFiles([path]);
            Refresh();
        }
        void First()
        {
            if (shortcut)
            {
                Options.Shortcuts.Remove(path);
                Options.Shortcuts.Insert(0, path);
                host.Save();
            }
            else Shelf.MoveFileFirst(path);
            ResetList(shortcut ? Workspace.Links : Workspace.Files);
        }
        var more = MenuButton("\uE712", "更多操作",
            (shortcut ? "在终端中打开" : "", () => host.Terminal(path)),
            (review ? "重新选择原件…" : "在资源管理器中显示",
                () => { if (review) SelectFiles(false); else DesktopHost.Launch(path, true); }),
            (index > 0 ? "移到最前" : "", First),
            (shortcut ? "移除入口" : "移出列表", Remove));
        return Block(Row, 9, Line(open, null, more.Gap(4, 0, 6)));
    }

    internal static string PreviewLine(string text)
    {
        // The card has room for a single line. Copy and edit still use the original.
        var line = new StringBuilder(100);
        bool space = false;
        foreach (var rune in text.EnumerateRunes())
        {
            if (Rune.IsWhiteSpace(rune)) { space = line.Length > 0; continue; }
            if (line.Length >= 96) { line.Append('…'); break; }
            if (space) { line.Append(' '); space = false; }
            if (rune.IsBmp) line.Append((char)rune.Value);
            else line.Append(rune.ToString());
        }
        return line.ToString();
    }

    private FrameworkElement TextRow(string text)
    {
        string preview = Options.TextPreview ? PreviewLine(text) : "暂存文字";
        var icon = Glyph("\uE8C8", 15, Accent);
        var copy = Tap(Line(Caption(preview, 13, Ink), icon.Gap(12, 0, 10)), "复制原文",
            () => host.Copy(text, true), height: 42, fill: Brushes.Transparent, radius: 9);
        copy.Padding = new Thickness(0);
        copy.HorizontalContentAlignment = HorizontalAlignment.Stretch;
        var more = MenuButton("\uE712", "更多操作", ("编辑…", () => host.EditText(text)),
            ("移除", () => { Shelf.RemoveText(text); Refresh(); }));
        return Block(Row, 9, Line(copy, null, more.Gap(4, 0, 6)));
    }

    private Button UndoButton()
    {
        undo.Interval = TimeSpan.FromMilliseconds(Math.Max(50, Shelf.UndoMilliseconds + 5));
        undo.Start();
        return Tap(Caption("撤销", 12, Accent, true), "撤销", () => host.Guard(() =>
        {
            Shelf.Undo();
            Refresh();
        }), height: 25, fill: Active);
    }
}
