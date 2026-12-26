using System;
using System.Collections.Generic;
using System.Linq;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using NotchBase.Core;
using static NotchBase.Desktop.SettingsUi;
using static NotchBase.SDK.ModuleSettingsUI;

namespace NotchBase.Desktop;

public sealed partial class SettingsWindow
{
    internal void ShowImported(string id, string status)
    {
        SelectSection(0);
        if (Model.Find(id) is not { } entry) return;
        bool visible = entry.Active && !(host.SafeMode && host.IsPlugin(id));
        string detail = visible ? $"第 {entry.Page + 1} 页" : "仍处于停用状态";
        var action = ButtonFor(visible ? "查看模块" : "在列表中显示", () =>
        {
            if (visible) host.RevealModule(id);
            else if (focusTargets.TryGetValue("Enable-" + id, out var target)) target.BringIntoView();
        });
        Identify(action, "ViewImportedModule");
        var result = Group([Pair(Caption($"{status}「{Model.Info(id).Title}」", detail), action)]);
        result.SetResourceReference(Border.BackgroundProperty, "Mint");
        Body.Children.Insert(0, result);
        action.Focus();
    }

    private void Modules()
    {
        var modules = Model.Modules;
        var import = ButtonFor("导入模块", () => host.ImportModule(null), "\uE896", ButtonStyle.Primary);
        Identify(import, "ImportModule");
        AutomationProperties.SetAcceleratorKey(import, "Ctrl+O");
        import.ToolTip = "选择模块文件（Ctrl+O）";
        var destination = host.SafeMode
            ? Caption("安全模式 · 原生模块已暂停", "可停用或移除模块。正常启动后会加载已启用的模块。")
            : Caption("拖入模块文件，预览后安装", ".notchmodule  ·  .notchplugin");
        var intake = Group([Pair(destination, import)]);
        intake.SetResourceReference(Border.BackgroundProperty, "Wash");
        Body.Children.Add(intake);
        OfferLocalCopies();
        var hint = Label(OpenHint + "用「…」调整顺序或移除模块。", 13, Tone.Muted);
        hint.Margin = new(0, 0, 0, 15);
        Body.Children.Add(hint);
        var disabled = modules.Where(m => !m.Enabled && !m.Removed).ToArray();
        var removed = modules.Where(m => m.Removed).ToArray();
        var toolbar = Inline();
        if (removed.Length > 0)
        {
            var restore = MenuButton($"已移除 · {removed.Length}", "\uE777", "重新添加模块", menu =>
            {
                foreach (var item in removed)
                    AddItem(menu, $"重新添加 {Model.Info(item.Id).Title}", () => Change(item.Id, true));
            });
            restore.Margin = Gap;
            Identify(restore, "RestoreModules");
            toolbar.Children.Add(restore);
        }

        var pageCount = MenuButton($"{Options.Pages} 页", "\uE8FD", "设置页数与翻页偏好", menu =>
        {
            foreach (int pages in Enumerable.Range(1, 6))
            {
                var choice = AddItem(menu, $"{pages} 页", () => SetPages(pages));
                choice.IsChecked = pages == Options.Pages;
            }
            if (Options.Pages > 1)
            {
                menu.Items.Add(new Separator());
                var remember = AddItem(menu, "记住上次浏览的页面", () =>
                {
                    Options.RememberPage = !Options.RememberPage;
                    Commit();
                });
                remember.IsChecked = Options.RememberPage;
            }
        });
        pageCount.Margin = Gap;
        Identify(pageCount, "PageCount");
        toolbar.Children.Add(pageCount);
        Body.Children.Add(Pair(Label($"已启用 · {modules.Count(m => m.Active)}", 14, Tone.Muted), toolbar));

        foreach (int page in Enumerable.Range(0, Options.Pages))
        {
            var rows = Model.OnPage(page).ToArray();
            bool selected = host.PreviewPage == page;
            string title = $"第 {page + 1} 页";
            string previewName = selected ? $"结束{title}预览" : $"预览{title}";
            var button = ButtonFor(title, () => Preview(page, $"PageTitle{page + 1}"), style: ButtonStyle.Quiet, name: previewName);
            Identify(button, $"PageTitle{page + 1}");
            button.ToolTip = previewName;
            button.FontWeight = FontWeights.SemiBold;
            button.FontSize = 15;
            button.Padding = new(0, 0, 8, 0);
            button.SetResourceReference(ForegroundProperty, selected ? "Deep" : "Ink");
            var heading = Inline(button, Label(rows.Length == 0 ? "空白页" : $"{rows.Length} 个模块", 12.5, Tone.Muted));
            var actions = Inline();
            if (rows.Length == 0 && modules.Any(m => m.Active))
            {
                actions.Children.Add(MenuButton("移入模块", "\uE710", $"移入模块到{title}", menu =>
                {
                    foreach (var item in modules.Where(m => m.Active))
                        AddItem(menu, $"{Model.Info(item.Id).Title}   ·   第 {item.Page + 1} 页",
                            () => Assign(item.Id, page));
                }, ButtonStyle.Quiet));
            }
            var preview = ButtonFor(selected ? "结束预览" : "预览", () => Preview(page, $"PreviewPage{page + 1}"),
                selected ? "\uE70E" : "\uE7B3", selected ? ButtonStyle.Action : ButtonStyle.Quiet, previewName);
            Identify(preview, $"PreviewPage{page + 1}");
            actions.Children.Add(preview);
            var bar = Pair(heading, actions);
            bar.Margin = new(0, page == 0 ? 10 : 0, 0, 0);
            Body.Children.Add(bar);
            if (rows.Length > 0)
            {
                var group = Group(rows.Select((item, i) => ModuleRow(item, i, rows.Length)), 60);
                if (selected) group.SetResourceReference(Border.BorderBrushProperty, "Accent");
                Body.Children.Add(group);
            }
            else
            {
                string emptyHint = disabled.Length > 0 ? "在下方启用模块" : removed.Length > 0 ? "从「已移除」重新添加模块" : "点击上方的「导入模块」";
                if (!modules.Any(m => m.Active) && page == 0)
                    Body.Children.Add(Group([Label(emptyHint, 13, Tone.Muted)]));
                else bar.Margin = new(0, 0, 0, 14);
            }
        }

        if (disabled.Length > 0)
        {
            Body.Children.Add(Heading("未启用", $"{disabled.Length} 个模块"));
            Body.Children.Add(Group(disabled.Select(item => ModuleRow(item, 0, 0)), 60));
        }
    }

    private FrameworkElement ModuleRow(Placement item, int index, int count)
    {
        var module = Model.Info(item.Id);
        var controls = Inline();
        if (item.Active && Options.Pages > 1)
        {
            var selector = Choice($"{module.Title}所在页", item.Page,
                Enumerable.Range(0, Options.Pages).Select(n => (n, $"第 {n + 1} 页")),
                p => Assign(item.Id, p), 83);
            selector.Margin = new(0, 0, 10, 0);
            Identify(selector, "Page-" + item.Id);
            controls.Children.Add(selector);
        }
        bool shared = Model.Cards.ContainsKey(item.Id);
        bool plugin = host.IsPlugin(item.Id);
        bool settings = host.HasCustomSettings(item.Id);
        if (shared || plugin || settings)
        {
            var edit = ButtonFor("", () => Configure(item.Id), settings ? "\uE713" : "\uE946",
                name: shared ? $"查看与导出{module.Title}" : settings ? module.Title + "设置" : module.Title + "来源与版本");
            Identify(edit, "Configure-" + item.Id);
            edit.Margin = new(0, 0, 9, 0);
            controls.Children.Add(edit);
        }
        var toggle = Switch(module.Title, item.Active, value => Change(item.Id, value));
        if (plugin && host.SafeMode && !item.Active) toggle.IsEnabled = false;
        Identify(toggle, "Enable-" + item.Id);
        controls.Children.Add(toggle);
        var more = MenuButton("", "\uE712", module.Title + "更多操作", menu =>
        {
            if (count > 1)
            {
                AddItem(menu, "上移", () => Move(item.Id, -1)).IsEnabled = index > 0;
                AddItem(menu, "下移", () => Move(item.Id, 1)).IsEnabled = index + 1 < count;
                menu.Items.Add(new Separator());
            }
            if (shared) AddItem(menu, "查看与导出…", () => Configure(item.Id));
            if (plugin) AddItem(menu, "来源与版本…", () => host.InspectPlugin(item.Id));
            AddItem(menu, shared ? "移除共享卡片…" : plugin ? "移除原生模块…" : "移除模块…", () => Change(item.Id, null));
        }, ButtonStyle.Quiet);
        more.Margin = new(5, 0, 0, 0);
        Identify(more, "More-" + item.Id);
        controls.Children.Add(more);

        var details = new DockPanel();
        details.Children.Add(Badge(module.Icon, item.Active));
        var description = plugin && host.SafeMode ? "安全模式下已暂停" : module.Description;
        details.Children.Add(Caption(module.Title, description, brief: true));
        return Pair(details, controls);
    }

    private void Assign(string id, int page)
    {
        Model.Assign(id, page);
        Commit();
    }

    private void Move(string id, int direction)
    {
        Model.Move(id, direction);
        Commit();
    }

    private void Change(string id, bool? enabled)
    {
        host.Guard(() => host.ChangeModule(id, enabled));
        // Cancelling a confirmation must also restore the switch.
        Refresh();
    }

    private void SetPages(int count)
    {
        if (Options.Pages == count) return;
        if (count < Options.Pages && !host.Ask($"将面板页数减至 {count} 页？",
                $"后续页面的模块会移到第 {count} 页。再次增加页数时，需手动移回。"))
            return;
        if (host.PreviewPage >= count) host.EndPreview();
        Model.Resize(count);
        Commit();
    }

    private static Button MenuButton(string text, string symbol, string name, Action<ContextMenu> populate,
        ButtonStyle style = ButtonStyle.Action)
    {
        var menu = new ContextMenu { Placement = PlacementMode.Bottom, FontSize = 14 };
        populate(menu);
        var button = ButtonFor(text, () => menu.IsOpen = true, symbol, style, name);
        if (button.Content is StackPanel label)
        {
            var arrow = Glyph("\uE70D", 10);
            arrow.Margin = new(6, 0, 0, 0);
            label.Children.Add(arrow);
        }
        button.ToolTip = name;
        menu.PlacementTarget = button;
        button.ContextMenu = menu;
        return button;
    }

    private static MenuItem AddItem(ContextMenu menu, string label, Action selected)
    {
        var option = new MenuItem { Header = new TextBlock { Text = label, TextTrimming = TextTrimming.CharacterEllipsis } };
        AutomationProperties.SetName(option, label);
        option.Click += (_, _) => selected();
        menu.Items.Add(option);
        return option;
    }
}
