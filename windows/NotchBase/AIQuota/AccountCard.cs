using System;
using System.Globalization;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Media;
using NotchBase.SDK;

namespace NotchBase.AIQuota;

internal static class AccountCard
{
    private static readonly Brush Accent = Ink(36, 214, 186);
    private static readonly Brush Active = Ink(24, 48, 45);
    private static readonly Brush Surface = Ink(36, 37, 39);
    private static readonly Brush Muted = Ink(185, 190, 193);
    private static readonly Brush Warning = Ink(255, 189, 100);

    private static Brush Ink(byte r, byte g, byte b)
    {
        var brush = new SolidColorBrush(Color.FromRgb(r, g, b));
        brush.Freeze();
        return brush;
    }

    public static void Draw(StackPanel root, QuotaSession session, DateTimeOffset now, bool wide,
        Action manage, Action refresh, Action<int> select)
    {
        root.Children.Clear();
        if (session.Entries.Count == 0)
        {
            var prompt = ModuleUI.Status("连接 Kimi、DeepSeek、Codex 或自定义 API");
            var start = ModuleUI.ActionButton("添加账户", manage, primary: true);
            start.Margin = new Thickness(12, 0, 0, 0);
            DockPanel.SetDock(start, Dock.Right);
            root.Children.Add(new DockPanel { MinHeight = 44, Children = { start, prompt } });
            return;
        }

        bool precise = session.RefreshSeconds is > 0 and < 60;
        var rows = new Grid();
        int columns = wide && session.Entries.Count > 1 ? 2 : 1;
        for (int i = 0; i < columns; ++i) rows.ColumnDefinitions.Add(new ColumnDefinition());
        for (int i = 0; i < session.Entries.Count; ++i)
        {
            if (i % columns == 0) rows.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
            var entry = session.Entries[i];
            var button = Account(entry, entry == session.Selected, now, precise, () => select(entry.Slot));
            Grid.SetRow(button, i / columns);
            Grid.SetColumn(button, i % columns);
            if (columns == 2)
            {
                if (i % 2 == 0 && i + 1 == session.Entries.Count) Grid.SetColumnSpan(button, 2);
                else button.Margin = i % 2 == 0 ? new Thickness(0, 0, 4, 6) : new Thickness(4, 0, 0, 6);
            }
            rows.Children.Add(button);
        }
        root.Children.Add(rows);
        var update = ModuleUI.ActionButton(session.Busy ? "刷新中…" : "刷新", refresh, primary: true);
        update.IsEnabled = !session.Busy;
        update.HorizontalAlignment = HorizontalAlignment.Right;
        var settings = ModuleUI.ActionButton("管理账户", manage);
        settings.HorizontalAlignment = HorizontalAlignment.Left;
        var frequency = Label(QuotaSession.IntervalLabel(session.RefreshSeconds), 11, Muted);
        frequency.HorizontalAlignment = HorizontalAlignment.Right;
        frequency.Margin = new Thickness(4, 0, 10, 0);
        DockPanel.SetDock(settings, Dock.Left);
        DockPanel.SetDock(update, Dock.Right);
        root.Children.Add(new DockPanel { Margin = new Thickness(0, 2, 0, 0), Children = { settings, update, frequency } });
    }

    private static Button Account(QuotaEntry entry, bool chosen, DateTimeOffset now, bool precise, Action select)
    {
        var stack = new StackPanel();
        bool expired = entry.IsExpired(now);
        bool old = expired || entry.Error != null;
        string title = (chosen ? "✓  " : "") + entry.Name;
        if (entry.Account.Alias.Length > 0) title += "  ·  " + entry.Account.Source;
        string updated = entry.Updated is { } time
            ? old ? "上次 " + Stamp(time, now, precise) : Stamp(time, now, precise) + " 更新"
            : entry.Error == null ? "待查询" : "";
        stack.Children.Add(Line(Label(title, 13, chosen ? Accent : Brushes.White, true), Label(updated, 11, Muted)));
        if (entry.Result is { } result)
        {
            foreach (var item in result.Values)
            {
                string caption = Caption(entry.Account.Provider, item);
                if (item.ResetUnix is long seconds)
                    caption += "  ·  " + Stamp(DateTimeOffset.FromUnixTimeSeconds(seconds), now) + " 重置";
                bool low = entry.Account.Threshold is decimal limit && item.Amount <= limit &&
                    (item.Unit == QuotaUnit.Percent || item == result.Primary);
                var amount = Label(item.Display(), 15, old ? Muted : low ? Warning : Brushes.White, strong: true);
                var description = Label(caption, 12, Muted);
                description.TextWrapping = TextWrapping.Wrap;
                var row = Line(description, amount);
                row.Margin = new Thickness(0, 4, 0, 0);
                stack.Children.Add(row);
                if (!old && item.Unit == QuotaUnit.Percent)
                {
                    var progress = ModuleUI.Progress((double)item.Amount / 100, caption);
                    if (low) progress.Foreground = Warning;
                    progress.Height = 4;
                    progress.Margin = new Thickness(0, 3, 0, 1);
                    stack.Children.Add(progress);
                }
            }
        }
        var problem = entry.Error ?? (expired ? "已到重置时间，请刷新" : null);
        if (!old && entry.Result?.ServiceAvailable is bool available)
            stack.Children.Add(Label(available ? "服务可用" : "服务暂不可用", 11, available ? Muted : Warning));
        if (problem != null)
        {
            var warning = ModuleUI.Status(problem, warning: true);
            warning.Margin = new Thickness(0, 5, 0, 0);
            stack.Children.Add(warning);
        }
        var button = ModuleUI.ActionButton("紧凑指示显示 " + entry.Name, select);
        button.Height = double.NaN;
        button.HorizontalContentAlignment = HorizontalAlignment.Stretch;
        button.Background = chosen ? Active : Surface;
        button.Padding = new Thickness(10, 8, 10, 8);
        button.Margin = new Thickness(0, 0, 0, 6);
        button.Content = stack;
        button.ToolTip = "在紧凑区显示 " + entry.Name;
        AutomationProperties.SetHelpText(button, title + "，" + entry.Compact(now) + "，" + (problem ?? updated));
        return button;
    }

    private static string Caption(QuotaProvider provider, QuotaValue item)
    {
        if (provider is QuotaProvider.Codex or QuotaProvider.Kimi)
        {
            return item.Minutes switch
            {
                null when provider == QuotaProvider.Kimi => "月度剩余",
                null => "剩余",
                int t when t % 1440 == 0 => $"{t / 1440} 天剩余",
                int t when t % 60 == 0 => $"{t / 60} 小时剩余",
                int t => $"{t} 分钟剩余"
            };
        }
        return item.Unit switch
        {
            QuotaUnit.CNY => "人民币余额",
            QuotaUnit.USD => "美元余额",
            _ => "剩余"
        };
    }

    private static string Stamp(DateTimeOffset value, DateTimeOffset now, bool precise = false)
    {
        var local = value.LocalDateTime;
        string format = local.Date == now.LocalDateTime.Date ? precise ? "HH:mm:ss" : "HH:mm" : "M/d HH:mm";
        return local.ToString(format, CultureInfo.InvariantCulture);
    }

    private static TextBlock Label(string text, double size, Brush color, bool strong = false) =>
        new() { Text = text, Foreground = color, FontSize = size, FontWeight = strong ? FontWeights.SemiBold : FontWeights.Normal,
            TextTrimming = TextTrimming.CharacterEllipsis, VerticalAlignment = VerticalAlignment.Center, ToolTip = text };

    private static DockPanel Line(TextBlock left, TextBlock right)
    {
        DockPanel.SetDock(right, Dock.Right);
        right.Margin = new Thickness(5, 0, 0, 0);
        return new DockPanel { Children = { right, left } };
    }
}
