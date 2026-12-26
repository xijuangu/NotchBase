using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using NotchBase.Core;
using NotchBase.SDK;
using static NotchBase.Desktop.SettingsUi;

namespace NotchBase.Desktop;

internal sealed partial class ModulePreferences : Window
{
    private readonly ISettingsHost host;
    private readonly string id;
    private Preferences Settings => host.Workspace.Settings;
    private Preferences draft = new();
    private Duration? focus;
    private Duration? rest;

    public bool Saved { get; private set; }

    public ModulePreferences(ISettingsHost host, string id, IDraftSettingsModule? module = null, Func<bool>? current = null)
    {
        this.host = host;
        this.id = id;
        InitializeComponent();
        Scroller.MaxHeight = Math.Clamp(SystemParameters.WorkArea.Height - 220, 150, 450);
        var info = host.Workspace.Info(id);
        var shared = host.Workspace.Cards.GetValueOrDefault(id);
        Title = info.Title + (shared == null ? "设置" : "");
        Header.Children.Add(Badge(info));
        Header.Children.Add(Label(Title, 18, strong: true));

        if (shared != null)
        {
            Reset.Visibility = Visibility.Collapsed;
            Save.Content = "导出副本…";
            Cancel.Content = "关闭";
            Save.Click += (_, _) => host.ExportCard(id);
            Body.Children.Add(Label($"{shared.Author}   ·   v{shared.Version}", 13, "Muted"));
            Body.Children.Add(Group(shared.Items.Select(row => Caption(row.Title, row.Value))));
            return;
        }
        if (module != null)
        {
            EditDraft(module, current!);
            return;
        }
        CopyOptions(Settings, draft);
        BuildForm();
        Reset.Click += (_, _) => { draft = new(); BuildForm(); };
        Save.Click += (_, _) => host.Guard(Apply);
    }

    private void EditDraft(IDraftSettingsModule module, Func<bool> current)
    {
        ModuleDraft? editor = null;
        bool compact = Settings.NoticeEnabled(id), system = Settings.SystemNotificationEnabled(id);
        void Build(bool defaults)
        {
            editor?.Dispose();
            Body.Children.Clear();
            Save.IsEnabled = true;
            editor = new ModuleDraft(() => Settings.ExtensionData.GetValueOrDefault(id), host.Alert,
                valid => Save.IsEnabled = valid, defaults);
            if (defaults) { compact = true; system = false; }
            try
            {
                var view = module.CreateSettingsView(editor);
                if (view is not { Parent: null } || view is Window) throw new InvalidOperationException();
                Body.Children.Add(view);
            }
            catch (Exception)
            {
                editor.Dispose();
                Save.IsEnabled = false;
                Body.Children.Add(Label("暂时无法显示模块设置，请重新打开。", 13, "Error"));
                return;
            }

            var rows = new List<FrameworkElement>();
            void Toggle(string title, string key, bool value, Action<bool> change)
            {
                var toggle = Switch(title, value, change);
                AutomationProperties.SetAutomationId(toggle, key);
                rows.Add(Pair(Label(title), toggle));
            }
            if (host.SupportsCompactNotices(id)) Toggle("允许紧凑通知", "ModuleNotices", compact, v => compact = v);
            if (host.SystemNotificationLabel(id) is { } label)
                Toggle(label, "ModuleSystemNotifications", system, v => system = v);
            if (rows.Count > 0) Body.Children.Add(Group(rows));
            if (host.SupportsCompactNotices(id) && !Settings.CompactNotices)
                Body.Children.Add(Label("在「面板与交互」开启紧凑通知后生效。", 13, "Muted"));
        }

        void ApplyDraft()
        {
            if (editor?.CanSave != true || !current()) return;
            var previous = Settings.ExtensionData.GetValueOrDefault(id);
            var values = editor.Merged();
            if (values.Count > 32) { host.Alert("设置项过多，请检查后重试。"); return; }
            bool oldCompact = Settings.NoticeEnabled(id), oldSystem = Settings.SystemNotificationEnabled(id);
            try
            {
                if (values.Count == 0) Settings.ExtensionData.Remove(id);
                else Settings.ExtensionData[id] = values;
                if (host.SupportsCompactNotices(id)) Settings.SetNoticeEnabled(id, compact);
                if (host.SystemNotificationLabel(id) != null) Settings.SetSystemNotification(id, system);
                Saved = host.Commit();
            }
            finally
            {
                if (!Saved)
                {
                    if (previous == null) Settings.ExtensionData.Remove(id);
                    else Settings.ExtensionData[id] = previous;
                    Settings.SetNoticeEnabled(id, oldCompact);
                    Settings.SetSystemNotification(id, oldSystem);
                }
            }
            if (Saved) Close();
        }

        Closed += (_, _) => editor?.Dispose();
        Reset.Click += (_, _) => Build(true);
        Save.Click += (_, _) => host.Guard(ApplyDraft);
        Build(false);
    }

    private void BuildForm()
    {
        Body.Children.Clear();
        void Note(string text) => Body.Children.Add(Label(text, 13, "Muted"));
        void Rows(params FrameworkElement[] items) => Body.Children.Add(Group(items));
        static FrameworkElement Toggle(string title, bool current, Action<bool> setter) =>
            Pair(Label(title), Switch(title, current, setter));

        switch (id)
        {
            case Workspace.Monitor:
                Rows(Pair(Label("刷新间隔"), Choice("刷新间隔", draft.SampleSeconds,
                        new[] { 1, 2, 5, 10 }.Select(n => (n, $"{n} 秒")), n => draft.SampleSeconds = n)),
                    Toggle("显示各核心负载", draft.ShowCores, v => draft.ShowCores = v));
                Note("面板和灵动岛都未显示此模块时，暂停采样。");
                break;
            case Workspace.Timer:
                var hint = Label("", 13, "Muted");
                void Validate()
                {
                    bool valid = focus?.Seconds != null && rest?.Seconds != null;
                    Save.IsEnabled = valid;
                    hint.Text = valid ? "在这里设置默认时长。临时调整本轮时长，请点击面板上的时间。"
                                      : "每段至少 1 秒。小时范围为 0–99，分钟和秒为 0–59。";
                    hint.SetResourceReference(ForegroundProperty, valid ? "Muted" : "Error");
                }
                focus = new Duration("专注", draft.FocusSeconds, Validate);
                rest = new Duration("休息", draft.RestSeconds, Validate);
                Rows(Pair(Label("专注"), focus.View), Pair(Label("休息"), rest.View));
                Body.Children.Add(hint);
                Validate();
                break;
            case Workspace.Links:
                Rows(Pair(Label("每页最多显示"), Choice("每页最多显示", draft.ShortcutCount,
                        Enumerable.Range(1, 10).Select(n => (n, $"{n} 项")), n => draft.ShortcutCount = n)),
                    Toggle("显示所在文件夹", draft.ShortcutFolders, v => draft.ShortcutFolders = v),
                    Toggle("在「快捷操作」中显示前 6 个入口", draft.ShortcutActions, v => draft.ShortcutActions = v),
                    Pair(Label("首选终端"), Choice("首选终端", draft.Terminal,
                        [("auto", "自动选择"), ("wt", "Windows Terminal"), ("powershell", "PowerShell"), ("cmd", "命令提示符")],
                        t => draft.Terminal = t, 185)));
                Note("用「… → 在终端中打开」进入文件夹或文件所在目录。");
                break;
        }

        if (host.SupportsCompactNotices(id))
        {
            var toggle = Switch("允许紧凑通知", draft.NoticeEnabled(id), value => draft.SetNoticeEnabled(id, value));
            AutomationProperties.SetAutomationId(toggle, "ModuleNotices");
            if (id == Workspace.Timer)
                Rows(Pair(Label("允许紧凑通知"), toggle),
                    Toggle("计时结束时发送系统通知", draft.TimerSystemNotifications, value => draft.TimerSystemNotifications = value));
            else Rows(Pair(Label("允许紧凑通知"), toggle));
            if (!Settings.CompactNotices) Note("在「面板与交互」开启紧凑通知后生效。");
        }
    }

    private void Apply()
    {
        if (id == Workspace.Timer && focus != null && rest != null)
        {
            if (focus.Seconds is not int f || rest.Seconds is not int r) return;
            draft.FocusSeconds = f;
            draft.RestSeconds = r;
        }
        var previousOptions = new Preferences();
        CopyOptions(Settings, previousOptions);
        CopyOptions(draft, Settings);
        if (host.Commit()) Close();
        else CopyOptions(previousOptions, Settings);
    }

    // Copy only this card's controls so changes in other parts of the app survive the dialog.
    private void CopyOptions(Preferences from, Preferences to)
    {
        if (host.SupportsCompactNotices(id)) to.SetNoticeEnabled(id, from.NoticeEnabled(id));
        switch (id)
        {
            case Workspace.Monitor:
                to.SampleSeconds = from.SampleSeconds;
                to.ShowCores = from.ShowCores;
                break;
            case Workspace.Timer:
                to.FocusSeconds = from.FocusSeconds;
                to.RestSeconds = from.RestSeconds;
                to.TimerSystemNotifications = from.TimerSystemNotifications;
                break;
            case Workspace.Links:
                to.ShortcutCount = from.ShortcutCount;
                to.ShortcutFolders = from.ShortcutFolders;
                to.ShortcutActions = from.ShortcutActions;
                to.Terminal = from.Terminal;
                break;
        }
    }

    private sealed class Duration
    {
        private readonly TextBox hours, minutes, seconds;
        public StackPanel View { get; } = Inline();
        public int? Seconds => Value(hours, 99) is int h && Value(minutes, 59) is int m && Value(seconds, 59) is int s &&
                               h + m + s > 0 ? h * 3600 + m * 60 + s : null;
        private static int? Value(TextBox box, int max) => int.TryParse(box.Text, NumberStyles.None,
            CultureInfo.InvariantCulture, out var n) && n >= 0 && n <= max ? n : null;

        public Duration(string title, int value, Action validate)
        {
            hours = Field(value / 3600, 99, "时");
            minutes = Field(value / 60 % 60, 59, "分");
            seconds = Field(value % 60, 59, "秒");

            TextBox Field(int initial, int max, string unit)
            {
                var number = new TextBox
                {
                    Text = initial.ToString("00"), MaxLength = 2, FontSize = 16, FontWeight = FontWeights.SemiBold,
                    Width = 44, Height = 32, TextAlignment = TextAlignment.Center,
                    VerticalContentAlignment = VerticalAlignment.Center, Background = System.Windows.Media.Brushes.Transparent,
                    BorderThickness = new(0)
                };
                AutomationProperties.SetName(number, title + unit);
                number.TextChanged += (_, _) => validate();
                var frame = new Border { Child = number, CornerRadius = new(7), BorderThickness = new(1) };
                frame.SetResourceReference(Border.BackgroundProperty, "Wash");
                number.GotKeyboardFocus += (_, _) =>
                {
                    frame.SetResourceReference(Border.BorderBrushProperty, "Accent");
                    number.SelectAll();
                };
                number.LostKeyboardFocus += (_, _) =>
                {
                    if (Value(number, max) is int n)
                    {
                        number.Text = n.ToString("00");
                        frame.ClearValue(Border.BorderBrushProperty);
                    }
                    else frame.BorderBrush = System.Windows.Media.Brushes.Firebrick;
                };
                number.PreviewMouseLeftButtonDown += (_, e) =>
                {
                    if (!number.IsKeyboardFocused) { number.Focus(); e.Handled = true; }
                };
                number.PreviewKeyDown += (_, e) =>
                {
                    if (e.Key is not (Key.Up or Key.Down)) return;
                    int n = (Value(number, max) ?? 0) + (e.Key == Key.Up ? 1 : -1);
                    number.Text = Math.Clamp(n, 0, max).ToString("00");
                    number.SelectAll();
                    e.Handled = true;
                };
                View.Children.Add(frame);
                var suffix = Label(unit, 13, "Muted");
                suffix.Margin = new(5, 0, 10, 0);
                View.Children.Add(suffix);
                return number;
            }
        }
    }
}
