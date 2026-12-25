using System;
using System.Security.Cryptography;
using System.Text;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Threading;
using NotchBase.SDK;

namespace NotchBase.AIQuota;

[NotchModule("dev.notchbase.ai-quota", "AI 额度", Icon = "\uE9D9", Summary = "查看账户余额、剩余用量和重置时间")]
public sealed class AIQuotaModule : IConfigurableModule, ICompactNoticeProvider, IModuleLayoutProvider
{
    private readonly Func<QuotaClient> create;
    private readonly Func<DateTimeOffset> clock;
    private QuotaSession? session;
    private IModuleContext? host;
    private DispatcherTimer? timer;
    private event Action? changed;
    private bool twoColumns;

    public ModuleSize IdealSize(ModuleSpace space) => space.Surface == ModuleSurface.Card
        ? new(Width: space.Available.Width) : default;

    public void LayoutDidChange(ModuleAllocation allocation)
    {
        if (allocation.Space.Surface != ModuleSurface.Card) return;
        bool wide = allocation.Size.Width >= 540;
        if (wide == twoColumns) return;
        twoColumns = wide;
        changed?.Invoke();
    }

    public AIQuotaModule() : this(() => new QuotaClient(), () => DateTimeOffset.UtcNow) { }

    internal AIQuotaModule(Func<QuotaClient> create, Func<DateTimeOffset> clock) =>
        (this.create, this.clock) = (create, clock);

    private QuotaSession Connect(IModuleContext context) =>
        new(context.Read, context.Write, new WindowsVault(), create, clock);

    public void Activate(IModuleContext context)
    {
        host = context;
        session = Connect(context);
        session.Alert += Post;
        session.Updated += Publish;
        if (context is IModulePresentation presentation)
        {
            presentation.VisibilityChanged += Visibility;
            presentation.Resumed += Resume;
        }
        if (session.Entries.Count != 0) Schedule();
    }

    public void Deactivate()
    {
        if (host is IModulePresentation presentation)
        {
            presentation.VisibilityChanged -= Visibility;
            presentation.Resumed -= Resume;
        }
        timer?.Stop();
        timer = null;
        changed = null;
        twoColumns = false;
        if (session != null)
        {
            session.Alert -= Post;
            session.Updated -= Publish;
            session.Dispose();
        }
        session = null;
        host = null;
    }

    private void Post(QuotaEntry entry, bool low)
    {
        if (host is ICompactNoticeHost notices)
            notices.Post(new(new(low ? NoticeIcon.Warning : NoticeIcon.Check, entry.Name),
                new(Text: (low ? "额度偏低 " : "额度已恢复 ") + entry.Compact(clock()))));
    }

    private void Visibility(bool _) => Resume();
    private void Resume()
    {
        if (session?.Entries.Count > 0) Schedule();
    }

    private void Schedule(bool manual = false)
    {
        // Defer until the host has attached the presentation and restored its settings.
        var owner = session;
        if (owner == null) return;
        Dispatcher.CurrentDispatcher.InvokeAsync(() => Refresh(owner, manual), DispatcherPriority.Background);
    }

    private async void Refresh(QuotaSession owner, bool manual)
    {
        if (session != owner) return;
        timer?.Stop();
        bool visible = (host as IModulePresentation)?.IsVisible ?? true;
        try
        {
            var work = owner.TickAsync(visible, manual);
            if (!work.IsCompleted) Publish();
            await work;
        }
        catch (Exception)
        {
            if (session == owner) host?.Notify("额度查询失败，请稍后刷新");
            return;
        }
        if (session != owner) return;
        Publish();
        if (owner.Next is not { } next) return;
        if (timer == null)
        {
            timer = new DispatcherTimer(DispatcherPriority.Background);
            timer.Tick += (_, _) => { timer?.Stop(); Resume(); };
        }
        // DispatcherTimer uses signed 32-bit milliseconds. A monthly reset can be further away.
        timer.Interval = TimeSpan.FromMilliseconds(Math.Clamp((next - clock()).TotalMilliseconds, 50, int.MaxValue));
        timer.Start();
    }

    private void Publish()
    {
        if (host is ICompactIndicatorHost indicator)
        {
            var now = clock();
            var entry = session?.Selected;
            var label = entry?.Compact(now);
            // Leave room for an exact token count or a fractional balance even in compact mode.
            bool valueOnly = session?.Width == QuotaWidth.Compact && label?.Length > 10;
            var width = session?.Width switch
            {
                QuotaWidth.Compact when valueOnly => CompactWidth.Flexible(94, 176),
                QuotaWidth.Compact => CompactWidth.Fixed(94),
                QuotaWidth.Wide => CompactWidth.Fixed(176),
                _ => CompactWidth.Flexible(92, 176)
            };
            double? progress = session?.Width != QuotaWidth.Compact && entry is { Error: null } &&
                !entry.IsExpired(now) && entry.Result?.Primary is { Unit: QuotaUnit.Percent } value
                ? (double)value.Amount / 100 : null;
            indicator.SetCompactIndicator(entry == null ? null :
                new CompactIndicator(valueOnly ? null : entry.Name, label, Progress: progress, Width: width));
        }
        changed?.Invoke();
    }

    public FrameworkElement CreateView(IModuleContext context)
    {
        var owner = session ?? throw new InvalidOperationException();
        var root = new StackPanel();
        void Render()
        {
            if (owner != session) return;
            AccountCard.Draw(root, owner, clock(), twoColumns, () => Manage(context), () => Schedule(manual: true),
                slot => { if (owner.Select(slot)) Schedule(); });
        }
        Render();
        root.Loaded += (_, _) => { changed += Render; Render(); };
        root.Unloaded += (_, _) => changed -= Render;
        return root;
    }

    private void Manage(IModuleContext context)
    {
        var window = new Window
        {
            Title = "AI 额度", Width = 400, SizeToContent = SizeToContent.Height,
            MaxHeight = Math.Max(180, SystemParameters.WorkArea.Height * .85),
            ResizeMode = ResizeMode.NoResize, ShowInTaskbar = false,
            WindowStartupLocation = WindowStartupLocation.CenterScreen,
            Background = Brushes.White, Foreground = Brushes.Black, FontSize = 14,
            Content = new ScrollViewer
            {
                Content = CreateSettingsView(context), Padding = new Thickness(22),
                VerticalScrollBarVisibility = ScrollBarVisibility.Auto
            }
        };
        window.ShowDialog();
    }

    public FrameworkElement CreateSettingsView(IModuleContext context)
    {
        // The host can open settings for a disabled module. That editor only
        // reads and writes settings and never activates network work.
        var owner = session ?? Connect(context);
        return new AccountEditor(owner, () => { if (session == owner) Schedule(); }).Build();
    }

    private sealed class WindowsVault : IQuotaVault
    {
        public string Seal(string key, string target)
        {
            byte[] bytes = Encoding.UTF8.GetBytes(key);
            try
            {
                return Convert.ToBase64String(ProtectedData.Protect(bytes, Encoding.UTF8.GetBytes(target),
                    DataProtectionScope.CurrentUser));
            }
            finally { CryptographicOperations.ZeroMemory(bytes); }
        }

        public string Open(string cipher, string target)
        {
            byte[] raw;
            try { raw = Convert.FromBase64String(cipher); }
            catch (FormatException) { throw new CryptographicException(); }
            byte[] bytes = ProtectedData.Unprotect(raw, Encoding.UTF8.GetBytes(target), DataProtectionScope.CurrentUser);
            try { return Encoding.UTF8.GetString(bytes); }
            finally { CryptographicOperations.ZeroMemory(bytes); }
        }
    }
}
