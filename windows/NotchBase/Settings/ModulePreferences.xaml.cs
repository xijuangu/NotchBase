using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using NotchBase.Core;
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

    public ModulePreferences(ISettingsHost host, string id)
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
        CopyOptions(Settings, draft);
        BuildForm();
        Reset.Click += (_, _) => { draft = new(); BuildForm(); };
        Save.Click += (_, _) => host.Guard(Apply);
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
                Note("卡片和紧凑提示都隐藏时暂停采样。");
                break;
            case Workspace.Files:
                Rows(Toggle("显示所在文件夹", draft.FileFolders, v => draft.FileFolders = v),
                    Toggle("成功拖出后从列表移除", draft.ConsumeFiles, v => draft.ConsumeFiles = v),
                    Toggle("退出后恢复文件列表", draft.RestoreFiles, v => draft.RestoreFiles = v));
                Note("列表只记录路径。文件移动或改名后，请重新拖入。");
                break;
            case Workspace.Text:
                Rows(Pair(Label("最多保留"), Choice("最多保留", draft.TextCapacity,
                        new[] { 6, 12, 24 }.Select(n => (n, $"{n} 段")), n => draft.TextCapacity = n)),
                    Toggle("显示文字预览", draft.TextPreview, v => draft.TextPreview = v),
                    Toggle("退出后恢复暂存文字", draft.RestoreText, v => draft.RestoreText = v));
                Note("开启恢复后，文字以明文保存在本机。调小容量会在下次添加时移除超出上限的旧文字。");
                break;
            case Workspace.Timer:
                var hint = Label("", 13, "Muted");
                void Validate()
                {
                    bool valid = focus?.Seconds != null && rest?.Seconds != null;
                    Save.IsEnabled = valid;
                    hint.Text = valid ? "这里设置默认时长。本轮时长可直接在面板上调整。"
                                      : "每段至少 1 秒。小时可填 0 至 99，分钟和秒可填 0 至 59。";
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
                    Toggle("将前 6 个入口加入快捷操作", draft.ShortcutActions, v => draft.ShortcutActions = v),
                    Pair(Label("首选终端"), Choice("首选终端", draft.Terminal,
                        [("auto", "自动选择"), ("wt", "Windows Terminal"), ("powershell", "PowerShell"), ("cmd", "命令提示符")],
                        t => draft.Terminal = t, 185)));
                Note("在入口的「…」菜单里选择用终端打开项目文件夹。");
                break;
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
        if (id is Workspace.Files or Workspace.Text)
        {
            bool file = id == Workspace.Files;
            bool restore = file ? draft.RestoreFiles : draft.RestoreText;
            bool previous = file ? Settings.RestoreFiles : Settings.RestoreText;
            if (previous != restore)
            {
                var detail = file ? "本机记录的文件路径将被清除，原件和当前列表保留。"
                                  : "本机保存的文字副本将被清除，当前列表可用到停用或退出。";
                if (!restore && MessageBox.Show(this, detail, "关闭退出恢复？", MessageBoxButton.OKCancel,
                        MessageBoxImage.Question, MessageBoxResult.Cancel) != MessageBoxResult.OK)
                    return;
                host.SetRestoration(id, restore);
                if (restore != (file ? Settings.RestoreFiles : Settings.RestoreText)) return;
            }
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
        switch (id)
        {
            case Workspace.Monitor:
                to.SampleSeconds = from.SampleSeconds;
                to.ShowCores = from.ShowCores;
                break;
            case Workspace.Files:
                to.FileFolders = from.FileFolders;
                to.ConsumeFiles = from.ConsumeFiles;
                to.RestoreFiles = from.RestoreFiles;
                break;
            case Workspace.Text:
                to.TextCapacity = from.TextCapacity;
                to.TextPreview = from.TextPreview;
                to.RestoreText = from.RestoreText;
                break;
            case Workspace.Timer:
                to.FocusSeconds = from.FocusSeconds;
                to.RestSeconds = from.RestSeconds;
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
