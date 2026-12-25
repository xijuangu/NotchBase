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

    public static void Draw(StackPanel root, QuotaSession session, DateTimeOffset now,
        Action manage, Action refresh, Action<int> select)
    {
        root.Children.Clear();
        if (session.Entries.Count == 0)
        {
            root.Children.Add(ModuleUI.Status("连接 Kimi、DeepSeek、Codex 或自定义 API"));
            var start = ModuleUI.ActionButton("添加账户", manage, primary: true);
            start.HorizontalAlignment = HorizontalAlignment.Left;
            start.Margin = new Thickness(0, 10, 0, 0);
            root.Children.Add(start);
            return;
        }

        foreach (var entry in session.Entries)
            root.Children.Add(Account(entry, entry == session.Selected, now, () => select(entry.Slot)));
        var update = ModuleUI.ActionButton(session.Busy ? "刷新中…" : "刷新", refresh, primary: true);
        update.IsEnabled = !session.Busy;
        update.HorizontalAlignment = HorizontalAlignment.Right;
        var settings = ModuleUI.ActionButton("管理账户", manage);
        settings.HorizontalAlignment = HorizontalAlignment.Left;
        root.Children.Add(new Grid { Margin = new Thickness(0, 2, 0, 0), Children = { settings, update } });
    }

    private static Button Account(QuotaEntry entry, bool chosen, DateTimeOffset now, Action select)
    {
        var stack = new StackPanel();
        bool expired = entry.IsExpired(now);
        bool old = expired || entry.Error != null;
        string title = (chosen ? "✓  " : "") + entry.Name;
        if (entry.Account.Alias.Length > 0) title += "  ·  " + entry.Account.Source;
        string updated = entry.Updated is { } time
            ? old ? "上次 " + Stamp(time, now) : Stamp(time, now) + " 更新"
            : entry.Error == null ? "待查询" : "";
        stack.Children.Add(Line(Label(title, 13, chosen ? Accent : Brushes.White, true), Label(updated, 11, Muted)));
        if (entry.Result is { } result)
        {
            foreach (var item in result.Values)
            {
                string caption = Caption(entry.Account.Provider, item);
                if (item.ResetUnix is long seconds)
                    caption += "  ·  " + Stamp(DateTimeOffset.FromUnixTimeSeconds(seconds), now) + " 重置";
                var amount = Label(item.Display(), 15, old ? Muted : Brushes.White, strong: true);
                var row = Line(Label(caption, 12, Muted), amount);
                row.Margin = new Thickness(0, 4, 0, 0);
                stack.Children.Add(row);
                if (!old && item.Unit == QuotaUnit.Percent)
                {
                    var progress = ModuleUI.Progress((double)item.Amount / 100, caption);
                    progress.Height = 3;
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

    private static string Stamp(DateTimeOffset value, DateTimeOffset now)
    {
        var local = value.LocalDateTime;
        string format = local.Date == now.LocalDateTime.Date ? "HH:mm" : "M/d HH:mm";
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
