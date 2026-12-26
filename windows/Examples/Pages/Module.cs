using System;
using System.Collections.Generic;
using System.Linq;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Media;
using NotchBase.SDK;
using static NotchBase.SDK.ModuleCardUI;

[NotchModule("org.example.pages", "分组清单", Icon = "\uE8FD", Summary = "按页勾选待办，全部完成后提醒")]
public sealed class PagesModule : IDraftSettingsModule, IModuleActionProvider, ITextDropReceiver,
    ICompactNoticeProvider, IModuleLayoutProvider
{
    private IModuleContext? owner;
    private Checklist list = new([]);
    private int page, size;
    private Action? render;

    public void Activate(IModuleContext context)
    {
        owner = context;
        list = Checklist.Load(((IModuleListStorage)context).ReadList("tasks"));
        ((IModuleActivity)context).SettingsChanged += ReadSettings;
        ReadSettings();
    }

    public void Deactivate()
    {
        if (owner is IModuleActivity activity) activity.SettingsChanged -= ReadSettings;
        render = null;
        owner = null;
    }

    private static int PageSize(IModuleContext context) => context.Read("size") switch
    {
        "4" => 4, "6" => 6, _ => 2
    };

    private void ReadSettings()
    {
        size = PageSize(owner!);
        page = Math.Min(page, Math.Max(0, list.Pages(size) - 1));
        UpdateCount();
        render?.Invoke();
    }

    public FrameworkElement CreateSettingsView(IModuleContext context)
    {
        var draft = (IModuleSettingsDraft)context;
        if (draft.RestoringDefaults) draft.CanSave = context.Write("size", null) && context.Write("hideCount", null);
        var picker = ModuleSettingsUI.Choice("每页项数", PageSize(context), [(2, "2 项"), (4, "4 项"), (6, "6 项")],
            value => draft.CanSave = context.Write("size", value == 2 ? null : value.ToString()));
        var count = ModuleSettingsUI.Switch("显示未完成数量", context.Read("hideCount") == null,
            show => draft.CanSave = context.Write("hideCount", show ? null : "yes"));
        return ModuleSettingsUI.Group([ModuleSettingsUI.Pair(ModuleSettingsUI.Label("每页项数"), picker),
            ModuleSettingsUI.Pair(ModuleSettingsUI.Label("显示未完成数量"), count)]);
    }

    private void UpdateCount() => (owner as IModulePresentation)?.SetCompactText(
        owner?.Read("hideCount") == null ? $"待办 {list.Remaining}" : null);

    private bool Save(Checklist? next, Action<string>? report = null)
    {
        if (owner is not IModuleListStorage store) return false;
        report ??= owner.Notify;
        if (next == null)
        {
            report("请每行输入一项，最多 100 项。每项最多 200 个字符，表情可能占多格。");
            return false;
        }
        if (!store.WriteList("tasks", next.Encode()))
        {
            render?.Invoke();
            report("未能保存，原清单已保留。请重试。");
            return false;
        }
        bool announce = next.FinishedOnce && !list.FinishedOnce;
        if (next.Items.Length > list.Items.Length) page = list.Items.Length / size;
        page = Math.Clamp(page, 0, Math.Max(0, next.Pages(size) - 1));
        list = next;
        UpdateCount();
        render?.Invoke();
        if (announce) ((ICompactNoticeDelivery)owner).Post(new(new(NoticeIcon.Check, "清单已完成")), NoticeKind.Result);
        return true;
    }

    public bool ReceiveText(string text) => Save(list.Add(text));
    public IReadOnlyList<ModuleAction> ModuleActions
    {
        get
        {
            var actions = new List<ModuleAction> { new("add", "新增待办", Add) };
            int first = Array.FindIndex(list.Items, item => !item.Done);
            if (first >= 0)
            {
                var task = list.Items[first];
                actions.Add(new("complete", "完成下一项", () =>
                {
                    if (first < list.Items.Length && ReferenceEquals(task, list.Items[first]))
                        Save(list.Mark(first, true));
                }));
            }
            if (list.Items.Any(item => item.Done)) actions.Add(new("clear", "清理已完成", Clear));
            return actions;
        }
    }

    private void Clear() => Save(list.ClearDone());

    private void Add() => (owner as IModuleInteraction)?.RunModal(() =>
    {
        var input = new TextBox
        {
            Height = 110, AcceptsReturn = true, TextWrapping = TextWrapping.Wrap, Padding = new Thickness(6),
            VerticalScrollBarVisibility = ScrollBarVisibility.Auto
        };
        AutomationProperties.SetName(input, "每行一项");
        var error = ModuleSettingsUI.Label("", 12, ModuleSettingsUI.Tone.Error);
        var dialog = new Window
        {
            Title = "新增待办", Width = 360, SizeToContent = SizeToContent.Height,
            WindowStartupLocation = WindowStartupLocation.CenterScreen, ResizeMode = ResizeMode.NoResize
        };
        var cancel = ModuleSettingsUI.ButtonFor("取消");
        cancel.IsCancel = true;
        var save = ModuleSettingsUI.ButtonFor("保存", () =>
        {
            if (Save(list.Add(input.Text), message => error.Text = message)) dialog.DialogResult = true;
        }, style: ModuleSettingsUI.ButtonStyle.Primary);
        dialog.Content = Gap(Stack(ModuleSettingsUI.Label("每行一项，保存后以明文留在本机。"), Gap(input, 0, 8, 0, 6), error,
            ModuleSettingsUI.Pair(new Border(), Inline(cancel, Gap(save, 8)))), 18, 18, 18, 18);
        dialog.Loaded += (_, _) => input.Focus();
        dialog.ShowDialog();
    });

    public FrameworkElement CreateView(IModuleContext context)
    {
        var summary = Caption("", 12, Soft, true);
        var empty = ModuleUI.Status("每行一项，拖入文字或点“新增”");
        var clear = ButtonFor("清理已完成", "清理已完成", Clear);
        var header = Line(summary, right: Inline(clear, Gap(ButtonFor("新增", "新增待办", Add), 6)));
        var position = Caption("", 12, Soft);
        var footer = Inline(ButtonFor("上一页", "清单上一页", () => Move(-1)),
            Gap(position, 10, 0, 10), ButtonFor("下一页", "清单下一页", () => Move(1)));
        footer.HorizontalAlignment = HorizontalAlignment.Right;
        var rows = new StackPanel();
        var card = Stack(header, Gap(empty, 0, 10), Gap(rows, 0, 4), Gap(footer, 0, 8));

        void Move(int delta)
        {
            int count = list.Pages(size);
            if (count < 2) return;
            page = (page + delta + count) % count;
            render?.Invoke();
        }

        // Keep each checkbox in place so a keyboard user can toggle it again without losing focus.
        var boxes = new List<(Border Frame, CheckBox Box)>();
        foreach (int slot in Enumerable.Range(0, 6))
        {
            var box = new CheckBox
            {
                Background = Brushes.Transparent, Foreground = Ink, Padding = new Thickness(8, 0, 0, 0),
                VerticalContentAlignment = VerticalAlignment.Center, HorizontalContentAlignment = HorizontalAlignment.Stretch
            };
            var frame = Block(Row, 8, box);
            frame.Padding = new Thickness(9, 0, 9, 0);
            frame.Height = 32;
            frame.BorderThickness = new Thickness(1.5);
            box.IsKeyboardFocusedChanged += (_, _) => frame.BorderBrush = box.IsKeyboardFocused ? Accent : null;
            frame.MouseEnter += (_, _) => frame.Background = Paint(0x363C3C);
            frame.MouseLeave += (_, _) => frame.Background = Row;
            // Native accessibility toggles and keyboard activation both change IsChecked.
            void Changed(object sender, RoutedEventArgs args)
            {
                int index = page * size + slot;
                bool done = box.IsChecked == true;
                if (render == Draw && index < list.Items.Length && list.Items[index].Done != done)
                    Save(list.Mark(index, done));
            }
            box.Checked += Changed;
            box.Unchecked += Changed;
            rows.Children.Add(Gap(frame, 0, 4));
            boxes.Add((frame, box));
        }

        void Draw()
        {
            int count = list.Pages(size);
            summary.Text = $"待办 {list.Remaining} / {list.Items.Length}";
            empty.Visibility = count == 0 ? Visibility.Visible : Visibility.Collapsed;
            clear.IsEnabled = list.Items.Any(item => item.Done);
            footer.Visibility = count > 1 ? Visibility.Visible : Visibility.Collapsed;
            position.Text = $"{page + 1} / {count}";
            for (int slot = 0; slot < boxes.Count; slot++)
            {
                var (frame, box) = boxes[slot];
                int index = page * size + slot;
                frame.Visibility = slot >= Math.Min(size, list.Items.Length) ? Visibility.Collapsed :
                    index < list.Items.Length ? Visibility.Visible : Visibility.Hidden;
                if (frame.Visibility != Visibility.Visible) continue;
                var item = list.Items[index];
                var label = Caption(item.Text, 13, item.Done ? Soft : Ink);
                if (item.Done) label.TextDecorations = TextDecorations.Strikethrough;
                box.Content = item.Done ? Line(label, right: Caption("已完成", 11, Accent)) : label;
                box.Background = item.Done ? Accent : Brushes.WhiteSmoke;
                box.IsChecked = item.Done;
                box.ToolTip = item.Text;
                AutomationProperties.SetName(box, item.Text);
                AutomationProperties.SetItemStatus(box, item.Done ? "已完成" : "未完成");
            }
        }
        card.Loaded += (_, _) => { render = Draw; Draw(); };
        card.Unloaded += (_, _) => { if (render == Draw) render = null; };
        Draw();
        return card;
    }

    private static Button ButtonFor(string text, string title, Action action)
    {
        var button = Tap(text, title, action);
        button.Focusable = true;
        button.IsKeyboardFocusedChanged += (_, _) =>
        {
            button.Background = button.IsKeyboardFocused ? Accent : Edge;
            button.Foreground = button.IsKeyboardFocused ? Brushes.Black : Ink;
        };
        return button;
    }

    public ModuleSize IdealSize(ModuleSpace space) => space.Surface == ModuleSurface.Card ? new(420) : default;
    public void LayoutDidChange(ModuleAllocation allocation) { }
}
