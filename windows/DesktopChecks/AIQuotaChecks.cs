using System;
using System.Collections.Generic;
using System.Linq;
using System.Net.Http;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Media;
using NotchBase.AIQuota;
using NotchBase.SDK;
using static NotchBase.Desktop.Program;

namespace NotchBase.Desktop;

internal static class AIQuotaChecks
{
    private sealed class Host : IModuleContext, IModulePresentation, ICompactIndicatorHost, ICompactNoticeHost
    {
        public Dictionary<string, string> Values { get; } = [];
        public bool RefuseWrites;
        public string? Read(string key) => Values.GetValueOrDefault(key);
        public bool Write(string key, string? value)
        {
            if (RefuseWrites) return false;
            if (value == null) Values.Remove(key);
            else Values[key] = value;
            return true;
        }

        public bool IsVisible { get; private set; }
        public event Action<bool>? VisibilityChanged;
        public event Action? Resumed;
        public void Show(bool show) { IsVisible = show; VisibilityChanged?.Invoke(show); }
        public void Resume() => Resumed?.Invoke();
        public void SetCompactText(string? text) => throw new InvalidOperationException();
        public bool RequestReveal() => throw new InvalidOperationException();
        public void Notify(string message) => throw new InvalidOperationException();
        public CompactIndicator? Indicator;
        public List<CompactNotice> Notices { get; } = [];
        public void SetCompactIndicator(CompactIndicator? indicator) => Indicator = indicator;
        public void InvalidateCompactLayout() { }
        public ICompactNoticeTicket? Post(CompactNotice notice) { Notices.Add(notice); return null; }
    }

    private sealed class Service : HttpMessageHandler
    {
        public int Requests;
        public bool Low;
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancellation)
        {
            Requests++;
            Require(request.Headers.Authorization?.Parameter == FixtureKey, "The saved synthetic credential was readable");
            string body = request.RequestUri?.Host switch
            {
                "api.kimi.com" when Low => """{"usages":{"limit_5h":{"used_ratio":0.92}}}""",
                "api.kimi.com" => """{"usages":{"limit_5h":{"used_ratio":0.32,"reset_time":"2027-01-01T10:00:00Z"},"limit_month_total":{"used_ratio":0.25,"reset_time":"2027-01-03T10:00:00Z"}}}""",
                "api.deepseek.com" => """{"is_available":true,"balance_infos":[{"currency":"CNY","total_balance":"49.56"},{"currency":"USD","total_balance":"12.08"}]}""",
                _ => throw new InvalidOperationException("Tests accept only configured providers")
            };
            return Task.FromResult(new HttpResponseMessage { Content = new StringContent(body) });
        }
    }

    private static Window Show(FrameworkElement body, bool dark = false)
    {
        var window = new Window
        {
            Width = 368, SizeToContent = SizeToContent.Height, ShowInTaskbar = false, WindowStyle = WindowStyle.None,
            Content = new Border
            {
                Padding = new Thickness(16), Child = body,
                Background = dark ? new SolidColorBrush(Color.FromRgb(21, 22, 23)) : Brushes.White
            }
        };
        window.Show();
        Pump();
        return window;
    }

    private static void Click(Window window, string name)
    {
        var button = SettingsChecks.Find<Button>(window).Single(b => AutomationProperties.GetName(b) == name);
        Require(button.IsEnabled, name);
        button.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
        Pump();
    }

    private const string FixtureKey = "local-synthetic-key";
    private static T Field<T>(Window window, string name) where T : FrameworkElement =>
        SettingsChecks.Find<T>(window).Single(b => AutomationProperties.GetName(b) == name);

    private static void Until(Func<bool> condition, string step)
    {
        for (int i = 0; !condition() && i < 60; i++) PumpFor(50);
        Require(condition(), step);
    }

    public static void Run()
    {
        var host = new Host();
        using var service = new Service();
        var module = new AIQuotaModule(() => new QuotaClient(service, () => null),
            () => new DateTimeOffset(2027, 1, 1, 9, 30, 0, TimeSpan.Zero));
        module.Activate(host);
        var card = Show(module.CreateView(host), dark: true);
        var editor = Show(module.CreateSettingsView(host));
        try
        {
            host.Show(true);
            host.Resume();
            PumpFor(80);
            Require(service.Requests == 0 && host.Values.Count == 0 &&
                    SettingsChecks.Find<Button>(card).Any(b => AutomationProperties.GetName(b) == "添加账户"),
                    "An empty AI quota card offers setup offline");
            Snapshot((FrameworkElement)card.Content, "ai-quota-empty.png");
            Snapshot((FrameworkElement)editor.Content, "ai-quota-settings.png");
            var provider = Field<ComboBox>(editor, "服务");
            provider.SelectedItem = "自定义 API";
            provider.SelectedItem = "Codex";
            provider.SelectedItem = "自定义 API";
            Pump();
            Field<ComboBox>(editor, "认证方式").SelectedItem = "Bearer";
            var key = Field<TextBox>(editor, "API 密钥");
            key.Text = " " + FixtureKey + " ";
            Require(key.Text.Trim() == FixtureKey && !key.IsUndoEnabled, "Plain text entry without key history");
            Field<TextBox>(editor, "查询地址").Text = "https://gateway.example/quota";
            Require(Field<TextBox>(editor, "API 密钥").Text.Length == 0,
                    "Editing the target clears the previous credential");
            Field<TextBox>(editor, "结果字段").Text = "data.items.0.remaining";
            Pump();
            Snapshot((FrameworkElement)editor.Content, "ai-quota-custom.png");
            provider.SelectedItem = "Kimi Coding Plan";
            Pump();
            Field<TextBox>(editor, "低额度提醒").Text = "20";
            Field<TextBox>(editor, "API 密钥").Text = FixtureKey;
            Click(editor, "保存");
            Until(() => host.Indicator?.Value == "68%", "Showing the added account requests its balances");
            Require(host.Indicator?.Progress == 0.68, "The SDK indicator includes remaining progress");
            Require(SettingsChecks.Find<TextBlock>(card).Any(t => t.Text.StartsWith("5 小时剩余")) &&
                SettingsChecks.Find<TextBlock>(card).Any(t => t.Text.StartsWith("月度剩余")) &&
                !SettingsChecks.Find<TextBlock>(card).Any(t => t.Text.StartsWith("7 天剩余")),
                "Window percentages explicitly describe remaining quota");
            Require(host.Values.Values.All(value => !value.Contains(FixtureKey)), "Preferences contain no plaintext key");
            Click(editor, "添加账户");
            Field<ComboBox>(editor, "服务").SelectedItem = "DeepSeek";
            Pump();
            Field<TextBox>(editor, "API 密钥").Text = FixtureKey;
            Click(editor, "保存");
            Until(() => SettingsChecks.Find<TextBlock>(card).Any(t => t.Text == "$12.08"), "All currencies are visible");
            Click(card, "紧凑指示显示 DeepSeek");
            Require(host.Indicator is { Text: "DeepSeek", Value: "¥49.56" }, "Selecting a card row switches indicators");
            Snapshot((FrameworkElement)card.Content, "ai-quota-card.png");
            Snapshot((FrameworkElement)editor.Content, "ai-quota-accounts.png");
            var space = new ModuleSpace(ModuleSurface.Card, new Size(600, 420));
            Require(module.IdealSize(space).Width == 600, "The quota card requests the available width");
            foreach (int width in new[] { 600, 336 })
            {
                card.Width = width + 32;
                module.LayoutDidChange(new(space, new Size(width, 240)));
                Pump();
                var second = Field<Button>(card, "紧凑指示显示 DeepSeek");
                Require(Grid.GetColumn(second) == (width == 600 ? 1 : 0), "Use the actual allocation for columns");
            }
            foreach (string name in new[] { "Kimi", "DeepSeek" })
            {
                var row = Field<Button>(card, "紧凑指示显示 " + name);
                var body = (FrameworkElement)row.Content;
                Require(body.ActualWidth >= row.ActualWidth - row.Padding.Left - row.Padding.Right - 2,
                    "Account content fills its own row and aligns values across accounts");
            }
            Require(SettingsChecks.Find<TextBlock>(editor).Any(t => t.Text.Contains("剩余 ≤ 20%")) &&
                SettingsChecks.Find<TextBlock>(editor).Count(t => t.Text == "DeepSeek" &&
                    t.Parent is StackPanel) == 1, "Thresholds include the unit and service names appear once");
            var frequency = Field<ComboBox>(editor, "自动刷新");
            Require(frequency.Items.Contains("每 15 秒") && frequency.Items.Contains("每 1 分钟"),
                "Fast refresh choices are visible");
            var compactWidth = Field<ComboBox>(editor, "紧凑宽度");
            compactWidth.SelectedItem = "精简";
            Until(() => host.Indicator?.Width == CompactWidth.Fixed(94), "The compact setting changes the indicator");
            compactWidth.SelectedItem = "自动";
            Pump();
            var compact = Field<ComboBox>(editor, "紧凑指示");
            Require(Equals(compact.SelectedItem, "DeepSeek"), "The account picker follows a selection from the card");
            var original = frequency.SelectedIndex;
            host.RefuseWrites = true;
            frequency.SelectedIndex = 0;
            compact.SelectedIndex = compact.Items.Count - 1;
            Pump();
            Require(frequency.SelectedIndex == original && Equals(compact.SelectedItem, "DeepSeek"),
                "Failed settings writes restore both saved choices");
            host.RefuseWrites = false;
            service.Low = true;
            Click(card, "刷新");
            Until(() => host.Notices.Count == 1, "A low balance posts a compact notice");
            service.Low = false;
            Click(card, "刷新");
            Until(() => host.Notices.Count == 2, "A recovery posts a separate compact notice");
            Require(host.Notices.All(notice => notice.IsValid), "Compact notices conform to the SDK");
            Click(editor, "编辑 DeepSeek");
            Require(Field<TextBox>(editor, "API 密钥").Text.Length == 0, "Opening settings never reveals credentials");
            Click(editor, "断开连接");
            Click(editor, "确认断开");
            Until(() => host.Indicator?.Text == "Kimi", "Disconnecting restores an available account");
        }
        finally
        {
            editor.Close();
            card.Close();
            module.Deactivate();
        }
    }
}
