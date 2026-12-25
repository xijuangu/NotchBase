using System;
using System.Globalization;
using System.Linq;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Media;
using NotchBase.SDK;

namespace NotchBase.AIQuota;

internal sealed class AccountEditor(QuotaSession session, Action changed)
{
    private readonly StackPanel root = new();
    private readonly TextBlock error = new()
    {
        Foreground = Brushes.Firebrick, TextWrapping = TextWrapping.Wrap,
        FontSize = 12, Margin = new Thickness(0, 8, 0, 0), Visibility = Visibility.Collapsed
    };

    private static readonly string[] Units = ["人民币 (CNY)", "美元 (USD)", "剩余百分比", "次数", "Token"];
    private static readonly Brush Ink = new SolidColorBrush(Color.FromRgb(19, 60, 57));
    private static readonly Brush Teal = new SolidColorBrush(Color.FromRgb(0, 113, 104));
    private static readonly Brush Subtle = new SolidColorBrush(Color.FromRgb(237, 244, 243));

    public FrameworkElement Build()
    {
        if (session.Entries.Count == 0) Edit(null);
        else Accounts();
        return root;
    }

    private void Begin(string title)
    {
        root.Children.Clear();
        error.Visibility = Visibility.Collapsed;
        root.Children.Add(new TextBlock
        {
            Text = title, FontSize = 18, FontWeight = FontWeights.SemiBold, Foreground = Ink,
            Margin = new Thickness(0, 0, 0, 10)
        });
    }

    private void Fail(string message)
    {
        error.Text = message;
        error.Visibility = Visibility.Visible;
        error.BringIntoView();
    }

    private void Accounts()
    {
        Begin("已连接账户");
        foreach (var entry in session.Entries)
        {
            var label = new StackPanel { VerticalAlignment = VerticalAlignment.Center };
            string name = entry.Account.Alias.Length > 0 ? entry.Name : entry.Account.Source;
            label.Children.Add(new TextBlock
            {
                Text = name, FontWeight = FontWeights.SemiBold, Foreground = Ink, FontSize = 14,
                TextTrimming = TextTrimming.CharacterEllipsis
            });
            var detail = name == entry.Account.Source ? "" : entry.Account.Source;
            if (entry.Account.Threshold is decimal threshold)
            {
                if (detail.Length > 0) detail += "  ·  ";
                detail += entry.Account.Provider switch
                {
                    QuotaProvider.DeepSeek => $"余额 ≤ {threshold}",
                    QuotaProvider.Custom => "剩余 ≤ " + new QuotaValue(threshold, entry.Account.Unit).Display(),
                    _ => $"剩余 ≤ {threshold}%"
                };
            }
            if (detail.Length > 0) label.Children.Add(Hint(detail));
            root.Children.Add(Line(label, Button("编辑", () => Edit(entry), name: "编辑 " + entry.Name)));
        }
        if (session.Entries.Count < 6)
        {
            var add = Button("添加账户", () => Edit(null), primary: true);
            add.HorizontalAlignment = HorizontalAlignment.Left;
            add.Margin = new Thickness(0, 2, 0, 4);
            root.Children.Add(add);
        }
        root.Children.Add(new Border { Background = Subtle, Height = 1, Margin = new Thickness(0, 12, 0, 14) });
        var intervals = QuotaSession.Intervals;
        var frequency = Choices("自动刷新", intervals.Select(QuotaSession.IntervalLabel).ToArray(),
            Array.IndexOf(intervals, session.RefreshSeconds));
        root.Children.Add(Row("自动刷新", frequency));
        SaveChoice(frequency, () => Array.IndexOf(intervals, session.RefreshSeconds),
            index => session.Configure(intervals[index], session.Rotate),
            "自动刷新设置未保存，请重试");
        var width = Choices("紧凑宽度", ["自动", "精简", "宽敞"], (int)session.Width);
        root.Children.Add(Row("紧凑宽度", width));
        SaveChoice(width, () => (int)session.Width,
            index => session.Configure(session.RefreshSeconds, session.Rotate, (QuotaWidth)index),
            "紧凑宽度未保存，请重试");
        if (session.Entries.Count > 1)
        {
            var accounts = session.Entries.ToList();
            var names = accounts.Select(item => item.Name).Append("每 10 秒轮播").ToArray();
            int Current() => session.Rotate ? names.Length - 1 : accounts.IndexOf(session.Selected!);
            var selected = Choices("紧凑指示", names, Current());
            root.Children.Add(Row("紧凑指示", selected));
            SaveChoice(selected, Current, index => index == names.Length - 1
                ? session.Configure(session.RefreshSeconds, true) : session.Select(accounts[index].Slot),
                "紧凑指示设置未保存，请重试");
        }
        root.Children.Add(Hint("模块可见时自动查询。开启提醒的账户在后台也会刷新，遇到限流会降低频率。选择手动后只在刷新时检查。"));
        root.Children.Add(error);
    }

    private void SaveChoice(ComboBox box, Func<int> current, Func<int, bool> save, string message)
    {
        void Sync() => box.SelectedIndex = current();
        box.Loaded += (_, _) => { session.OptionsChanged += Sync; Sync(); };
        box.Unloaded += (_, _) => session.OptionsChanged -= Sync;
        box.SelectionChanged += (_, _) =>
        {
            int index = box.SelectedIndex;
            if (index == current() || index < 0) return;
            if (!save(index))
            {
                Sync();
                Fail(message);
                return;
            }
            error.Visibility = Visibility.Collapsed;
            changed();
        };
    }

    private void Edit(QuotaEntry? entry)
    {
        var original = entry?.Account ?? new QuotaAccount(QuotaProvider.Kimi);
        Begin(entry == null ? "添加账户" : "编辑账户");
        var services = Enum.GetValues<QuotaProvider>().Select(provider => new QuotaAccount(provider).Source).ToArray();
        var service = Choices("服务", services, (int)original.Provider);
        root.Children.Add(Row("服务", service));
        var alias = Input("账户名称", original.Alias, 16);
        root.Children.Add(Row("账户名称", alias, "选填"));
        var details = new StackPanel();
        root.Children.Add(details);
        var threshold = Input("低额度提醒", original.Threshold?.ToString(CultureInfo.CurrentCulture) ?? "", 18);
        var thresholdCaption = Hint("");
        root.Children.Add(Row("低额度提醒", threshold, "选填"));
        root.Children.Add(thresholdCaption);
        root.Children.Add(error);
        // Validate the full pasted key on save instead of silently truncating it.
        var key = Input("API 密钥", "", 0);
        key.IsUndoEnabled = false;
        key.SpellCheck.IsEnabled = false;
        key.Unloaded += (_, _) => key.Clear();
        key.ToolTip = "可直接粘贴，输入时可见。已保存的密钥不会回填。";
        var address = Input("查询地址", original.Url, 512);
        var field = Input("结果字段", original.Field, 128);
        var unit = Choices("单位", Units, (int)original.Unit);
        var auth = Choices("认证方式", ["无需认证", "Bearer", "X-API-Key"], (int)original.Auth);
        var keyRow = Row("API 密钥", key);
        var keyNote = Hint("");
        QuotaProvider Provider() => (QuotaProvider)service.SelectedIndex;
        void AuthChanged()
        {
            // A typed secret belongs to the target the user saw when entering it.
            key.Clear();
            var provider = Provider();
            bool needsKey = provider is QuotaProvider.Kimi or QuotaProvider.DeepSeek ||
                provider == QuotaProvider.Custom && auth.SelectedIndex > 0;
            keyRow.Visibility = keyNote.Visibility = needsKey ? Visibility.Visible : Visibility.Collapsed;
            bool reuse = entry != null && provider == original.Provider && original.Cipher != null &&
                (provider != QuotaProvider.Custom || address.Text.Trim() == original.Url && (int)original.Auth == auth.SelectedIndex);
            keyNote.Text = reuse ? "留空沿用已保存的密钥" : provider switch
            {
                QuotaProvider.Kimi => "在 Kimi Code 控制台创建用于查看会员额度的密钥。",
                QuotaProvider.DeepSeek => "使用 DeepSeek 开放平台的 API 密钥。",
                _ => "密钥由 Windows 保护，仅用于上面的查询地址。"
            };
        }
        void UnitChanged()
        {
            string type = ThresholdUnit(Provider(), (QuotaUnit)unit.SelectedIndex);
            thresholdCaption.Text = $"当{type}降到设定值或更低时提醒，恢复后再提醒一次。";
            if (Provider() == QuotaProvider.DeepSeek) thresholdCaption.Text += "多币种按第一项判断。";
        }
        var custom = new StackPanel
        {
            Children =
            {
                Row("查询地址", address), Hint("填写 HTTPS GET 地址，密钥单独填写。"),
                Row("认证方式", auth), Row("结果字段", field), Hint("例如 data.items.0.remaining"), Row("单位", unit)
            }
        };
        var codexHint = Hint("使用本机 Codex CLI 已登录的 ChatGPT 账户查询剩余额度和重置时间。");
        details.Children.Add(custom);
        details.Children.Add(codexHint);
        details.Children.Add(keyRow);
        details.Children.Add(keyNote);
        void Details()
        {
            custom.Visibility = Provider() == QuotaProvider.Custom ? Visibility.Visible : Visibility.Collapsed;
            codexHint.Visibility = Provider() == QuotaProvider.Codex ? Visibility.Visible : Visibility.Collapsed;
            AuthChanged();
            UnitChanged();
        }
        service.SelectionChanged += (_, _) =>
        {
            error.Visibility = Visibility.Collapsed;
            threshold.Clear();
            Details();
        };
        unit.SelectionChanged += (_, _) => { threshold.Clear(); UnitChanged(); };
        auth.SelectionChanged += (_, _) => AuthChanged();
        address.TextChanged += (_, _) => AuthChanged();
        Details();

        void Save()
        {
            decimal? value = null;
            string amount = threshold.Text.Trim();
            if (amount.Length != 0)
            {
                if (!decimal.TryParse(amount, NumberStyles.AllowDecimalPoint, CultureInfo.CurrentCulture, out var number) &&
                    !decimal.TryParse(amount, NumberStyles.AllowDecimalPoint, CultureInfo.InvariantCulture, out number))
                { Fail("请填写非负数或留空"); return; }
                value = number;
            }
            var account = new QuotaAccount(Provider(), Alias: alias.Text.Trim(), Threshold: value);
            if (Provider() == QuotaProvider.Custom)
                account = account with { Url = address.Text.Trim(), Field = field.Text.Trim(),
                    Auth = (QuotaAuth)auth.SelectedIndex, Unit = (QuotaUnit)unit.SelectedIndex };
            var problem = session.Save(entry?.Slot, account, key.Text.Trim());
            if (problem != null) { Fail(problem); return; }
            key.Clear();
            Accounts();
            changed();
        }

        var actions = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Right };
        if (entry != null || session.Entries.Count > 0)
            actions.Children.Add(Button("取消", () => { key.Clear(); Accounts(); }));
        actions.Children.Add(Button("保存", Save, primary: true));
        var disconnect = new StackPanel();
        if (entry != null)
        {
            var remove = Button("断开连接", () =>
            {
                disconnect.Children.Clear();
                var confirm = Button("确认断开", () =>
                {
                    if (!session.Disconnect(entry.Slot)) { Fail("断开失败，请重试"); return; }
                    key.Clear();
                    Accounts();
                    changed();
                });
                confirm.Foreground = Brushes.Firebrick;
                disconnect.Children.Add(confirm);
            });
            remove.Foreground = Brushes.Firebrick;
            disconnect.Children.Add(remove);
        }
        var footer = Line(disconnect, actions);
        footer.Margin = new Thickness(0, 18, 0, 0);
        root.Children.Add(footer);
    }

    private static string ThresholdUnit(QuotaProvider provider, QuotaUnit unit) => provider switch
    {
        QuotaProvider.Codex or QuotaProvider.Kimi => "最低剩余百分比",
        QuotaProvider.DeepSeek => "可用余额",
        _ => Units[(int)unit]
    };

    private static T Named<T>(T item, string name) where T : Control
    {
        AutomationProperties.SetName(item, name);
        return item;
    }

    private static TextBlock Hint(string text) => new()
    {
        Text = text, FontSize = 12, TextWrapping = TextWrapping.Wrap, Foreground = Brushes.DimGray,
        Margin = new Thickness(0, 0, 0, 10)
    };

    private static Button Button(string title, Action action, bool primary = false, string? name = null)
    {
        var button = ModuleUI.ActionButton(title, action, primary);
        button.Background = primary ? Teal : Subtle;
        button.Foreground = primary ? Brushes.White : Ink;
        button.Margin = new Thickness(3, 0, 3, 0);
        button.HorizontalAlignment = HorizontalAlignment.Left;
        return Named(button, name ?? title);
    }

    private static TextBox Input(string label, string text, int length) => Named(new TextBox
    {
        Text = text, MaxLength = length, Height = 30, Padding = new Thickness(6, 2, 6, 2),
        VerticalContentAlignment = VerticalAlignment.Center
    }, label);

    private static ComboBox Choices(string label, string[] values, int index) => Named(new ComboBox
    {
        ItemsSource = values, SelectedIndex = index, Height = 30, Padding = new Thickness(6, 2, 6, 2),
        VerticalContentAlignment = VerticalAlignment.Center
    }, label);

    private static DockPanel Row(string label, Control control, string? optional = null)
    {
        var caption = new TextBlock
        {
            Text = label, Foreground = Ink, Width = 98, FontSize = 13,
            VerticalAlignment = VerticalAlignment.Center, TextWrapping = TextWrapping.Wrap
        };
        if (optional != null)
            caption.Inlines.Add(new System.Windows.Documents.Run(" " + optional) { FontSize = 10, Foreground = Brushes.Gray });
        DockPanel.SetDock(caption, Dock.Left);
        return new DockPanel { Margin = new Thickness(0, 0, 0, 10), Children = { caption, control } };
    }

    private static DockPanel Line(FrameworkElement body, FrameworkElement action)
    {
        DockPanel.SetDock(action, Dock.Right);
        action.VerticalAlignment = VerticalAlignment.Center;
        return new DockPanel { Margin = new Thickness(0, 0, 0, 5), Children = { action, body } };
    }
}
