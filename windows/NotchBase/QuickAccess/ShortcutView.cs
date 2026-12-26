using System;
using System.IO;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Media;
using NotchBase.SDK;
using static NotchBase.SDK.ModuleCardUI;

namespace NotchBase.QuickAccess;

public sealed partial class QuickAccessModule
{
    private void ShowOptions(Button anchor, params (string Title, Action Click)[] items)
    {
        var menu = new ContextMenu { PlacementTarget = anchor, Placement = PlacementMode.Bottom, MinWidth = 155 };
        foreach (var (title, click) in items)
        {
            if (title.Length == 0) continue;
            var item = new MenuItem { Header = title, Padding = new Thickness(6, 4, 8, 4) };
            item.Click += (_, _) => click();
            menu.Items.Add(item);
        }
        Interaction?.ShowMenu(menu);
    }

    private Button MenuButton(string glyph, string title, params (string Title, Action Click)[] items)
    {
        Button? tap = null;
        tap = Tap(Glyph(glyph, 14, Soft), title, () => ShowOptions(tap!, items), 26, 26, Brushes.Transparent);
        return tap;
    }

    private void AddShortcut()
    {
        var menu = new ContextMenu { Placement = PlacementMode.MousePoint };
        foreach (bool folder in new[] { false, true })
        {
            var item = new MenuItem { Header = folder ? "选择文件夹…" : "选择应用或文件…" };
            item.Click += (_, _) => Choose(folder);
            menu.Items.Add(item);
        }
        Interaction?.ShowMenu(menu);
    }

    public FrameworkElement CreateView(IModuleContext context)
    {
        var items = shortcuts.Items;
        if (items.Count == 0)
            return Empty("\uE734", "添加常用入口", "应用、文件或项目文件夹", "添加", AddShortcut);

        int per = options.Count;
        int pageCount = (items.Count + per - 1) / per;
        page = Math.Clamp(page, 0, pageCount - 1);
        int first = page * per;
        var rows = new Grid();
        rows.ColumnDefinitions.Add(new ColumnDefinition());
        rows.ColumnDefinitions.Add(new ColumnDefinition());
        // Round the same row boxes and margins at every DPI, including the last page.
        // A single MinHeight rounds the sum differently from a stack of actual rows.
        int slots = Math.Min(items.Count, per);
        int rowHeight = options.ShowFolders ? 42 : 34;
        for (int i = first; i < first + slots; i++)
        {
            var row = i >= items.Count ? new Border { IsHitTestVisible = false } :
                ShortcutRow(items[i], i);
            row.Height = rowHeight;
            rows.Children.Add(row);
        }
        // Keep the current page, controls and placeholder slots while the available width changes.
        void ArrangeRows(int columns)
        {
            rows.RowDefinitions.Clear();
            for (int i = 0; i < slots; i++)
            {
                if (i % columns == 0) rows.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
                var item = (FrameworkElement)rows.Children[i];
                int line = i / columns, column = i % columns;
                bool single = columns == 1 || i == slots - 1 && column == 0;
                Grid.SetRow(item, line);
                Grid.SetColumn(item, column);
                Grid.SetColumnSpan(item, single ? 2 : 1);
                item.Margin = new Thickness(column == 0 ? 0 : 3, line == 0 ? 0 : 5, !single && column == 0 ? 3 : 0, 0);
            }
        }
        ArrangeRows(1);
        rows.SizeChanged += (_, e) =>
        {
            if (e.WidthChanged && (e.PreviousSize.Width >= 510) != (e.NewSize.Width >= 510))
                ArrangeRows(e.NewSize.Width >= 510 ? 2 : 1);
        };
        var left = Inline(Tool("\uE710", "添加入口", AddShortcut, false, 25),
            Gap(Caption($"{items.Count} 项", 11, Muted, true), 6));
        var right = Inline();
        if (pageCount > 1)
        {
            void Next(int delta)
            {
                page = (page + pageCount + delta) % pageCount;
                Interaction?.RefreshCard();
            }
            right.Children.Add(Tool("\uE76B", "上一页", () => Next(-1), false, 25));
            right.Children.Add(Gap(Caption($"{page + 1} / {pageCount}", 11, Ink, true), 7, 0, 7));
            right.Children.Add(Tool("\uE76C", "下一页", () => Next(1), false, 25));
        }
        return Stack(rows, Gap(Line(left, null, right), 0, 8));
    }

    private FrameworkElement ShortcutRow(string path, int index)
    {
        string name = ShortcutList.Name(path);
        var label = Stack(Caption(name, 12.5, Ink, true));
        label.VerticalAlignment = VerticalAlignment.Center;
        if (options.ShowFolders)
        {
            string parent = Path.GetDirectoryName(path) ?? path;
            var hint = Caption(ShortcutList.Name(parent), 11, Muted);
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
        var open = Tap(Line(label, Gap(box, 7, 0, 9)), name, () => WithShortcut(path, () => launch(path, false)),
            height: options.ShowFolders ? 42 : 34, fill: Brushes.Transparent, radius: 9);
        open.Padding = new Thickness(0);
        open.HorizontalContentAlignment = HorizontalAlignment.Stretch;
        open.ToolTip = path;
        AutomationProperties.SetAutomationId(open, "Shortcut-" + index);
        var more = MenuButton("\uE712", "更多操作",
            ("在终端中打开", () => WithShortcut(path, () => terminal(path, options.Terminal))),
            ("在资源管理器中显示", () => WithShortcut(path, () => launch(path, true))),
            (index > 0 ? "移到最前" : "", () => WithShortcut(path, () => Apply(shortcuts.Add([path]), 0))),
            ("移除入口", () => WithShortcut(path, () => Apply(shortcuts.Remove(path), page))));
        return Block(Row, 9, Line(open, null, Gap(more, 4, 0, 6)));
    }
}
