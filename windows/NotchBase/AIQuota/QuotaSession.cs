using System;
using System.Collections.Generic;
using System.Linq;
using System.Security.Cryptography;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;

namespace NotchBase.AIQuota;

internal interface IQuotaVault
{
    string Seal(string key, string target);
    string Open(string cipher, string target);
}

internal enum QuotaWidth { Automatic, Compact, Wide }

internal sealed class QuotaEntry(int slot, QuotaAccount account)
{
    public int Slot { get; } = slot;
    public QuotaAccount Account { get; set; } = account;
    public string Name => Account.Display;
    public QuotaResult? Result { get; set; }
    public string? Error { get; set; }
    public bool RateLimited { get; set; }
    public DateTimeOffset? Attempted { get; set; }
    public DateTimeOffset? Updated { get; set; }
    public long? NextReset => Result?.Values.Min(value => value.ResetUnix);
    public bool IsExpired(DateTimeOffset now) => NextReset <= now.ToUnixTimeSeconds();

    public string Compact(DateTimeOffset now) =>
        Error != null || IsExpired(now) ? "待刷新" : Result?.Primary?.Display() ?? "待查询";
}

internal sealed class QuotaSession : IDisposable
{
    private const int Maximum = 6;
    internal static readonly int[] Intervals = [0, 15, 30, 60, 120, 180, 300, 600, 900, 1800, 3600];
    internal static string IntervalLabel(int seconds) => seconds switch
    {
        0 => "手动",
        < 60 => $"每 {seconds} 秒",
        _ => $"每 {seconds / 60} 分钟"
    };
    private readonly Func<string, string?, bool> write;
    private readonly IQuotaVault vault;
    private readonly Lazy<QuotaClient> client;
    private readonly Func<DateTimeOffset> clock;
    private readonly List<QuotaEntry> entries = [];
    private bool visible, disposed;
    private CancellationTokenSource? active;
    private QuotaEntry? reading;
    public bool Busy => active != null;
    // Preserve minute-based profiles. Older versions treat a sub-minute choice as manual.
    private sealed record Options(int Minutes = 15, bool Rotate = false, int Selected = 0,
        int? SubminuteSeconds = null, QuotaWidth Width = QuotaWidth.Automatic);
    private Options options = new();
    private int selected;
    private DateTimeOffset? rotation;

    public QuotaSession(Func<string, string?> read, Func<string, string?, bool> write, IQuotaVault vault,
        Func<QuotaClient> create, Func<DateTimeOffset> clock)
    {
        this.write = write;
        this.vault = vault;
        client = new(create);
        this.clock = clock;
        if (read("options") is { } saved)
        {
            try
            {
                if (JsonSerializer.Deserialize<Options>(saved) is { } value)
                    options = value.Minutes is >= 0 and <= 60 && Intervals.Contains(value.SubminuteSeconds ?? value.Minutes * 60)
                        ? value : value with { Minutes = 15, SubminuteSeconds = null };
            }
            catch (JsonException) { }
        }
        selected = options.Selected;
        for (int slot = 0; slot < Maximum; ++slot)
        {
            if (read($"account-{slot}") is not { } raw) continue;
            try
            {
                var account = JsonSerializer.Deserialize<QuotaAccount>(raw);
                if (account != null && account.Validate() == null) entries.Add(new(slot, account));
            }
            catch (JsonException) { }
        }
    }

    public IReadOnlyList<QuotaEntry> Entries => entries;
    public event Action<QuotaEntry, bool>? Alert;
    public event Action? Updated;
    public event Action? OptionsChanged;
    public int RefreshSeconds => options.SubminuteSeconds ?? options.Minutes * 60;
    public QuotaWidth Width => Enum.IsDefined(options.Width) ? options.Width : QuotaWidth.Automatic;
    public bool Rotate => options.Rotate;
    public QuotaEntry? Selected => entries.Find(entry => entry.Slot == selected) ?? entries.FirstOrDefault();

    public bool Select(int slot)
    {
        if (!entries.Exists(entry => entry.Slot == slot)) return false;
        var changed = options with { Selected = slot, Rotate = false };
        if (!write("options", JsonSerializer.Serialize(changed))) return false;
        options = changed;
        selected = slot;
        rotation = CanRotate ? clock().AddSeconds(10) : null;
        OptionsChanged?.Invoke();
        return true;
    }

    public bool Configure(int seconds, bool rotate, QuotaWidth? width = null)
    {
        if (!Intervals.Contains(seconds) || width.HasValue && !Enum.IsDefined(width.Value)) return false;
        var changed = options with
        {
            Minutes = seconds / 60, SubminuteSeconds = seconds is > 0 and < 60 ? seconds : null,
            Rotate = rotate, Width = width ?? Width
        };
        if (!write("options", JsonSerializer.Serialize(changed))) return false;
        options = changed;
        rotation = CanRotate ? clock().AddSeconds(10) : null;
        OptionsChanged?.Invoke();
        return true;
    }

    private DateTimeOffset? Due(QuotaEntry entry)
    {
        if (RefreshSeconds == 0 || !visible && !entry.Account.Threshold.HasValue) return null;
        if (entry.Attempted is not { } attempted) return clock();
        int minimum = entry.RateLimited ? 300 : entry.Error != null ? 60 : 0;
        var next = attempted.AddSeconds(Math.Max(RefreshSeconds, minimum));
        var future = entry.Result?.Values.Where(row => row.ResetUnix > attempted.ToUnixTimeSeconds()).Min(row => row.ResetUnix);
        if (entry.Error == null && future is long reset && reset < next.ToUnixTimeSeconds())
            next = DateTimeOffset.FromUnixTimeSeconds(reset);
        return next;
    }

    private bool CanRotate => visible && Rotate && entries.Count > 1;
    public DateTimeOffset? Next
    {
        get
        {
            if (disposed || entries.Count == 0) return null;
            DateTimeOffset? next = Busy ? null : entries.Select(Due).Min();
            // A manual card still has a display deadline. Due() keeps network reads opt-in.
            if (visible && RefreshSeconds == 0 && !Busy)
            {
                long now = clock().ToUnixTimeSeconds();
                var reset = entries.Where(row => row.Error == null && row.NextReset > now).Min(row => row.NextReset);
                if (reset.HasValue) next = DateTimeOffset.FromUnixTimeSeconds(reset.Value);
            }
            if (CanRotate && (next == null || rotation < next)) return rotation;
            return next;
        }
    }

    private static string Target(int slot, QuotaAccount account) =>
        $"NotchBase/AIQuota/{slot}/{account.Provider}/{account.Authentication}/{account.Endpoint}";

    public string? Save(int? slot, QuotaAccount account, string? key)
    {
        if (account.Validate() is { } error) return error;
        var previous = entries.Find(item => item.Slot == slot);
        if (account.Provider == QuotaProvider.Codex &&
            entries.Any(item => item != previous && item.Account.Provider == QuotaProvider.Codex))
            return "已连接本机的 Codex 账户";
        bool Taken(string name) => entries.Any(item => item != previous &&
            string.Equals(item.Name, name, StringComparison.OrdinalIgnoreCase));
        if (account.Alias.Length > 0 && Taken(account.Display)) return "请换一个账户名称";
        if (Taken(account.Display))
        {
            string name = account.Display;
            for (int i = 2; Taken(account.Display); i++) account = account with { Alias = $"{name} {i}" };
        }
        if (slot != null && previous == null) return "账户已断开";
        if (slot == null && entries.Count == Maximum) return "最多连接 6 个账户";
        int index = slot ?? Enumerable.Range(0, Maximum).First(i => entries.All(item => item.Slot != i));
        string? cipher = null;
        if (account.Authentication != QuotaAuth.None)
        {
            string target = Target(index, account);
            try
            {
                if (string.IsNullOrEmpty(key) && previous?.Account.Cipher is { } saved &&
                    Target(index, previous.Account) == target)
                {
                    cipher = saved;
                    key = vault.Open(saved, target);
                }
                if (key == null || !QuotaAccount.ValidKey(key)) return "请为当前服务输入 API Key";
                if (account.Url.Contains(key, StringComparison.Ordinal) || account.Field.Contains(key, StringComparison.Ordinal) ||
                    account.Alias.Contains(key, StringComparison.Ordinal))
                    return "请只在密钥栏输入 API Key";
                cipher ??= vault.Seal(key, target);
            }
            catch (CryptographicException) { return "请重新输入 API Key 后保存"; }
        }
        var updated = account with { Cipher = cipher, Low = null };
        if (previous != null && (previous.Account with { Alias = updated.Alias, Low = null }) == updated)
            updated = updated with { Low = previous.Account.Low };
        if (!write($"account-{index}", JsonSerializer.Serialize(updated))) return "保存失败，请重试";
        if (previous != null)
        {
            entries.Remove(previous);
            if (reading == previous) active?.Cancel();
        }
        entries.Add(new(index, updated));
        entries.Sort((a, b) => a.Slot.CompareTo(b.Slot));
        return null;
    }

    public bool Disconnect(int slot)
    {
        var entry = entries.Find(item => item.Slot == slot);
        if (entry == null) return false;
        var remaining = entries.FirstOrDefault(item => item != entry)?.Slot ?? 0;
        var changed = options with
        {
            Selected = options.Selected == slot ? remaining : options.Selected,
            Rotate = options.Rotate && entries.Count > 2
        };
        if (changed != options && !write("options", JsonSerializer.Serialize(changed))) return false;
        if (!write($"account-{slot}", null))
        {
            if (changed != options) write("options", JsonSerializer.Serialize(options));
            return false;
        }
        options = changed;
        if (selected == slot || !options.Rotate) selected = changed.Selected;
        entries.Remove(entry);
        if (reading == entry) active?.Cancel();
        return true;
    }

    public async Task TickAsync(bool visible, bool manual = false)
    {
        if (disposed) return;
        this.visible = visible;
        if (!CanRotate) rotation = null;
        else if (rotation == null) rotation = clock().AddSeconds(10);
        else if (rotation <= clock())
        {
            selected = entries[(entries.IndexOf(Selected!) + 1) % entries.Count].Slot;
            rotation = clock().AddSeconds(10);
        }
        if (Busy || entries.Count == 0 || !manual && !(Next <= clock())) return;
        using var work = new CancellationTokenSource();
        active = work;
        try
        {
            foreach (var entry in entries.ToArray())
            {
                if (disposed || !entries.Contains(entry) || !manual && !(Due(entry) <= clock())) continue;
                reading = entry;
                await ReadAsync(entry, work.Token);
                if (work.IsCancellationRequested) return;
                Updated?.Invoke();
            }
        }
        catch (OperationCanceledException) when (work.IsCancellationRequested) { }
        finally
        {
            reading = null;
            active = null;
        }
    }

    private async Task ReadAsync(QuotaEntry entry, CancellationToken token)
    {
        var account = entry.Account;
        QuotaResult result;
        try
        {
            string? key = account.Cipher is string cipher ? vault.Open(cipher, Target(entry.Slot, account)) : null;
            result = await client.Value.ReadAsync(account, key, token);
        }
        catch (CryptographicException) { result = QuotaResult.Failed("请重新输入 API Key"); }
        if (disposed || token.IsCancellationRequested || !entries.Contains(entry)) return;
        entry.Attempted = clock();
        entry.Error = result.Error;
        entry.RateLimited = result.RateLimited;
        if (entry.Error != null) return;
        entry.Result = result;
        entry.Updated = entry.Attempted;
        if (!entry.IsExpired(clock()) && account.Threshold is decimal threshold && entry.Result.Primary is { } value)
        {
            QuotaUnit? low = value.Amount <= threshold ? value.Unit : null;
            if (low == account.Low) return;
            entry.Account = account with { Low = low };
            write($"account-{entry.Slot}", JsonSerializer.Serialize(entry.Account));
            if (low != null || account.Low == value.Unit) Alert?.Invoke(entry, low != null);
        }
    }

    public void Dispose()
    {
        if (disposed) return;
        disposed = true;
        active?.Cancel();
        if (client.IsValueCreated) client.Value.Dispose();
    }
}
