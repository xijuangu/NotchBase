using System;
using System.Collections.Generic;
using System.Linq;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using NotchBase.Core;
using static NotchBase.Desktop.SettingsUi;

namespace NotchBase.Desktop;

public sealed partial class SettingsWindow
{
    private string OpenHint => Options.EdgeWake switch
    {
        EdgeWake.Dwell => "鼠标移到屏幕顶边中央，稍作停留即可展开面板。",
        EdgeWake.Click => "点击屏幕顶边中央即可展开面板。",
        EdgeWake.Both => "在屏幕顶边中央停留或点击即可展开面板。",
        _ when Options.Island && !Options.ClickThrough => Options.Hover
            ? "鼠标悬停在灵动岛上即可展开面板。" : "点击灵动岛可查看对应模块。",
        _ when Options.PanelShortcut is { } key && host.ShortcutError == null => $"按 {key.Label} 可展开或收起面板。",
        _ => "可点击任务栏通知区域的 NotchBase 图标展开面板。"
    };

    private void Interaction()
    {
        void Section(string title, IEnumerable<FrameworkElement> rows)
        {
            var group = Group(rows, verticalPadding: 7);
            group.Margin = new(0, 6, 0, 10);
            Body.Children.Add(Heading(title));
            Body.Children.Add(group);
        }

        var policy = new EdgePolicy(Options);
        var wake = Choice("顶边唤醒", Options.EdgeWake, new[]
        {
            (EdgeWake.Dwell, "停留展开"), (EdgeWake.Click, "点击展开"),
            (EdgeWake.Both, "停留或点击展开"), (EdgeWake.Off, "关闭")
        }, v => Change(Options.EdgeWake, v, x => Options.EdgeWake = x), 164);
        Identify(wake, "EdgeWake");
        string hint = policy.ClickableEdge ? "点击顶边中央即可展开。" :
            policy.DwellAtEdge ? "在屏幕顶边中央稍作停留。" : OpenHint;
        Section("展开与收起", [
            Pair(Caption("顶边唤醒", hint), wake),
            Delays(policy.DwellAtEdge || policy.WholeIsland),
            ShortcutRow()
        ]);

        var island = new List<FrameworkElement>
        {
            Toggle("Island", "常驻灵动岛", "收起后在屏幕顶部显示模块摘要。",
                Options.Island, v => Options.Island = v)
        };
        if (Options.Island)
        {
            island.Add(IslandModules());
            island.Add(Toggle("ClickThrough", "鼠标穿透", policy.PassThrough
                ? "可直接点击或拖动下方的标签页。" : "点击摘要查看模块，右键打开快捷操作。",
                Options.ClickThrough, v => Options.ClickThrough = v));
            if (!policy.PassThrough)
                island.Add(Toggle("Hover", "悬停展开", Options.Hover
                    ? "悬停在灵动岛任意位置即可展开。" : "鼠标经过时灵动岛完全不透明。",
                    Options.Hover, v => Options.Hover = v));
            island.Add(OpacityControls(policy.PassThrough));
        }
        Section("收起时的显示", island);
        Section("提醒", NoticeSettings());
        var width = Choice("面板宽度上限", Options.PanelWidth, new[]
        {
            (PanelWidth.Standard, "标准"), (PanelWidth.Medium, "适中"), (PanelWidth.Wide, "宽敞")
        }, v => Change(Options.PanelWidth, v, x => Options.PanelWidth = x), 164);
        Identify(width, "PanelWidth");
        Section("位置与动画", [DisplayOptions(), Pair(Label("面板宽度上限"), width)]);
    }

    private bool showNoticeSources;

    private IEnumerable<FrameworkElement> NoticeSettings()
    {
        yield return Toggle("CompactNotices", "紧凑通知", "平时隐藏灵动岛时，也会短暂显示提醒。",
            Options.CompactNotices, value => Options.CompactNotices = value);
        yield return Toggle("ResultNoticeSound", "结果提示音", "连续收到多条结果时只响一次，进度更新保持静音。",
            Options.ResultNoticeSound, value => Options.ResultNoticeSound = value);
        var modules = Model.Modules.Where(m => !m.Removed && host.SupportsCompactNotices(m.Id)).ToArray();
        var count = modules.Count(m => Options.NoticeEnabled(m.Id));
        var list = ButtonFor($"{count} 个模块", () =>
        {
            showNoticeSources = !showNoticeSources;
            Refresh();
            focusTargets["NoticeSources"].BringIntoView();
        }, showNoticeSources ? "\uE70E" : "\uE70D", "Quiet", "允许提醒的模块");
        Identify(list, "NoticeSources");
        AutomationProperties.SetHelpText(list, $"允许 {count} 个模块提醒，" + (showNoticeSources ? "收起列表" : "展开列表"));
        yield return Pair(Label("允许提醒的模块"), list);
        if (showNoticeSources)
        {
            foreach (var module in modules)
            {
                string id = module.Id, name = Model.Info(id).Title;
                var allow = Switch($"允许{name}提醒", Options.NoticeEnabled(id), value =>
                    Change(Options.NoticeEnabled(id), value, enabled => Options.SetNoticeEnabled(id, enabled)));
                Identify(allow, "Notice-" + id);
                var label = Label(module.Active ? name : name + "（已停用）");
                label.TextTrimming = TextTrimming.CharacterEllipsis;
                label.TextWrapping = TextWrapping.NoWrap;
                label.ToolTip = name;
                label.Margin = new Thickness(14, 0, 10, 0);
                yield return Pair(label, allow);
            }
        }
        foreach (var module in Model.Modules.Where(m => !m.Removed))
        {
            var id = module.Id;
            if (host.SystemNotificationLabel(id) is not { } label) continue;
            yield return Toggle("SystemNotification-" + id, label, "由 Windows 设置决定如何显示。",
                Options.SystemNotificationEnabled(id), enabled => Options.SetSystemNotification(id, enabled));
        }
        yield return Toggle("TimerSystemNotifications", "计时结束时发送系统通知", "由 Windows 设置决定如何显示。",
            Options.TimerSystemNotifications, value => Options.TimerSystemNotifications = value);
    }

    private FrameworkElement DisplayOptions()
    {

        var screens = new List<(string Key, string Text)> { ("pointer", "跟随鼠标"), ("primary", "主显示器") };
        screens.AddRange(host.Displays.Select(display => (display.Key, display.Value)));
        if (!screens.Any(s => s.Key == Options.Display)) screens.Add((Options.Display, "已断开的显示器"));
        var display = Choice("显示器", Options.Display, screens,
            v => Change(Options.Display, v, x => Options.Display = x), 220);
        Identify(display, "Display");
        display.Width = double.NaN;
        display.MaxWidth = 220;
        display.ToolTip = display.SelectedItem;
        var motion = Switch("减少动态效果", Options.ReduceMotion,
            v => Change(Options.ReduceMotion, v, x => Options.ReduceMotion = x));
        Identify(motion, "ReduceMotion");
        motion.Margin = Gap;
        var right = Inline(Label("减少动态效果"), motion);
        right.Margin = new(24, 0, 0, 0);
        var row = new DockPanel();
        var title = Label("显示器");
        title.Margin = new(0, 0, 10, 0);
        row.Children.Add(title);
        DockPanel.SetDock(right, Dock.Right);
        row.Children.Add(right);
        row.Children.Add(display);
        return row;
    }

    private void Change<T>(T old, T value, Action<T> assign)
    {
        assign(value);
        if (!host.Commit()) assign(old);
        Refresh();
    }

    private FrameworkElement Toggle(string id, string title, string? hint, bool current, Action<bool> assign)
    {
        var check = Switch(title, current, v => Change(current, v, assign));
        Identify(check, id);
        return Pair(hint == null ? Label(title) : Caption(title, hint), check);
    }

    private FrameworkElement Delays(bool showOpen)
    {
        FrameworkElement Delay(string id, string title, int current, int[] choices, Action<int> assign)
        {
            var options = choices.Append(current).Distinct().Order()
                .Select(n => (n, n == 0 ? "立即" : $"{n / 1000d:0.###} 秒"));
            var picker = Choice(title, current, options, v => Change(current, v, assign), showOpen ? 104 : 164);
            Identify(picker, id);
            return Pair(Label(title), picker);
        }

        var close = Delay("CloseDelay", "收起延迟", Options.CloseDelay,
            [100, 250, 500, 750, 1000, 1500, 2000], v => Options.CloseDelay = v);
        if (!showOpen) return close;
        var open = Delay("OpenDelay", "停留时间", Options.OpenDelay,
            [0, 100, 180, 200, 300, 400, 500, 750, 1000], v => Options.OpenDelay = v);
        var row = new UniformGrid { Columns = 2 };
        open.Margin = new(0, 0, 12, 0);
        close.Margin = new(12, 0, 0, 0);
        row.Children.Add(open);
        row.Children.Add(close);
        return row;
    }

    private FrameworkElement IslandModules()
    {
        var saved = Options.IslandModules;
        string first = saved.ElementAtOrDefault(0) ?? "";
        string second = saved.ElementAtOrDefault(1) ?? "";
        var active = Model.Modules.Where(module => module.Active).OrderBy(module => module.Page)
            .Select(module => (module.Id, Model.Info(module.Id).Title)).ToList();

        void Apply(string left, string right)
        {
            Options.IslandModules = left == "" ? [] : right == "" ? [left] : [left, right];
            if (!host.Commit()) Options.IslandModules = saved;
            Refresh();
        }

        ComboBox Picker(string selected, bool primary)
        {
            var choices = new List<(string Id, string Title)> { ("", primary ? "自动" : "仅显示第一项") };
            choices.AddRange(active.Where(item => primary || item.Id != first));
            if (selected != "" && !Model.Active(selected))
            {
                var state = Model.Find(selected) is { } module
                    ? (module.Removed ? "已移除" : "已停用") + " · " + Model.Info(selected).Title
                    : "暂不可用";
                choices.Add((selected, state));
            }

            var picker = Choice(primary ? "常驻灵动岛第一个模块" : "常驻灵动岛第二个模块", selected, choices, id =>
            {
                // Picking the right module on the left swaps their order.
                if (primary) Apply(id, id == second ? first : second);
                else Apply(first, id);
            }, first == "" ? 220 : 134);
            Identify(picker, primary ? "IslandModule1" : "IslandModule2");
            picker.ToolTip = first == "" ? "计时期间显示倒计时，空闲时显示 CPU 与内存" : picker.SelectedItem;
            return picker;
        }

        var row = Inline(Picker(first, true));
        if (first != "")
        {
            var next = Picker(second, false);
            next.Margin = Gap;
            row.Children.Add(next);
        }
        return Pair(Label("显示的模块"), row);
    }

    private Button? recorder;
    private TextBlock? shortcutHint;
    internal bool RecordingShortcut => recorder != null;
    private string ShortcutTitle => Options.PanelShortcut?.Label ?? "录制快捷键";

    private FrameworkElement ShortcutRow()
    {
        var note = Label("", 12.5);
        shortcutHint = note;
        ShortcutMessage(host.ShortcutError, error: true);

        var record = ButtonFor(ShortcutTitle, StartRecording, name: "录制面板快捷键");
        Identify(record, "RecordShortcut");
        record.MinWidth = 126;
        record.LostKeyboardFocus += (_, _) => StopRecording();
        var actions = Inline(record);
        if (Options.PanelShortcut is { } saved)
        {
            AutomationProperties.SetHelpText(record, $"当前为 {saved.Label}，点击可更改。");
            var clear = ButtonFor("清除", () => SaveShortcut(null), style: "Quiet", name: "清除面板快捷键");
            Identify(clear, "ClearShortcut");
            clear.Margin = Gap;
            actions.Children.Add(clear);
        }
        var row = new StackPanel();
        row.Children.Add(Pair(Label("全局快捷键"), actions));
        row.Children.Add(note);
        return row;
    }

    private void ShortcutMessage(string? text, bool error = false)
    {
        if (shortcutHint == null) return;
        shortcutHint.Text = text ?? "";
        shortcutHint.SetResourceReference(TextBlock.ForegroundProperty, error ? "Error" : "Muted");
        shortcutHint.Visibility = text == null ? Visibility.Collapsed : Visibility.Visible;
        shortcutHint.Margin = new(0, 6, 0, 0);
    }

    private void StartRecording()
    {
        if (RecordingShortcut) { StopRecording(); return; }
        recorder = (Button)focusTargets["RecordShortcut"];
        recorder.Focus();
        recorder.Content = "按下组合键…";
        ShortcutMessage("按住 Ctrl、Alt、Shift 中的两到三个键，再按字母、数字或空格。按 Esc 取消。");
        shortcutHint?.BringIntoView();
    }

    private void StopRecording()
    {
        if (recorder == null) return;
        recorder.Content = ShortcutTitle;
        recorder = null;
        ShortcutMessage(host.ShortcutError, error: true);
    }

    private void RecordKey(KeyEventArgs e)
    {
        var key = e.Key switch { Key.System => e.SystemKey, Key.ImeProcessed => e.ImeProcessedKey, _ => e.Key };
        e.Handled = key != Key.Tab;
        if (key is Key.Tab or Key.Escape) { StopRecording(); return; }
        if (e.IsRepeat || key is Key.LeftCtrl or Key.RightCtrl or Key.LeftShift or Key.RightShift or Key.LeftAlt or Key.RightAlt)
            return;
        var next = new PanelShortcut((int)Keyboard.Modifiers, KeyInterop.VirtualKeyFromKey(key));
        if (!next.Valid)
        {
            ShortcutMessage("请同时按住 Ctrl、Alt、Shift 中的两到三个键，再按字母、数字或空格。按 Esc 取消。", true);
            return;
        }
        SaveShortcut(next);
    }

    private void SaveShortcut(PanelShortcut? next)
    {
        StopRecording();
        if (host.ChangeShortcut(next) is { } error) { ShortcutMessage(error, true); return; }
        Refresh();
        focusTargets["RecordShortcut"].Focus();
    }

    private FrameworkElement OpacityControls(bool showPointer)
    {
        var rows = new StackPanel();
        var saved = (Options.IslandOpacity, Options.PointerOpacity);
        bool updating = false;
        Slider SliderRow(string id, string title, int min, int max, int initial)
        {
            var label = Label($"{initial}%", 13, "Deep", strong: true);
            label.Width = 50;
            label.TextAlignment = TextAlignment.Right;
            var slider = new Slider
            {
                Minimum = min, Maximum = max, Value = initial, Width = 170,
                SmallChange = 5, LargeChange = 10, TickFrequency = 5,
                IsSnapToTickEnabled = true, IsMoveToPointEnabled = true
            };
            Identify(slider, id);
            slider.SetResourceReference(StyleProperty, "OpacitySlider");
            AutomationProperties.SetName(slider, id == "IslandOpacity" ? "常驻灵动岛不透明度" : title);
            var row = Pair(Label(title), Inline(slider, label));
            if (rows.Children.Count != 0) row.Margin = new(0, 12, 0, 0);
            rows.Children.Add(row);
            slider.ValueChanged += (_, _) => label.Text = $"{slider.Value:0}%";
            return slider;
        }

        var normal = SliderRow("IslandOpacity", "常驻不透明度", 20, 100, saved.IslandOpacity);
        var over = showPointer ? SliderRow("PointerOpacity", "经过时不透明度", 0, saved.IslandOpacity, saved.PointerOpacity) : null;
        void Apply(int opacity, int pointer)
        {
            updating = true;
            Options.IslandOpacity = opacity;
            Options.PointerOpacity = Math.Min(opacity, pointer);
            normal.Value = opacity;
            if (over != null)
            {
                over.Maximum = opacity;
                over.Value = Options.PointerOpacity;
            }
            updating = false;
            host.PreviewIslandOpacity();
        }

        // One write for a drag or a held arrow key, including a change to both sliders.
        void SaveValue()
        {
            if (updating || saved == (Options.IslandOpacity, Options.PointerOpacity)) return;
            if (host.Save()) saved = (Options.IslandOpacity, Options.PointerOpacity);
            else Apply(saved.IslandOpacity, saved.PointerOpacity);
        }

        void Watch(Slider slider)
        {
            bool keyHeld = false;
            slider.ValueChanged += (_, _) =>
            {
                if (updating) return;
                Apply((int)Math.Round(normal.Value), slider == normal ? saved.PointerOpacity : (int)Math.Round(slider.Value));
                if (!slider.IsMouseCaptureWithin && !keyHeld) SaveValue();
            };
            slider.IsMouseCaptureWithinChanged += (_, _) => { if (!slider.IsMouseCaptureWithin) SaveValue(); };
            slider.PreviewKeyDown += (_, _) => keyHeld = true;
            slider.PreviewKeyUp += (_, _) => { keyHeld = false; SaveValue(); };
            slider.LostKeyboardFocus += (_, _) => { keyHeld = false; SaveValue(); };
            slider.Unloaded += (_, _) => SaveValue();
        }

        Watch(normal);
        if (over != null) Watch(over);
        return rows;
    }
}
