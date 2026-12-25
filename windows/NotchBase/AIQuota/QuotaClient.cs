using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Net.Http;
using System.Net.Http.Headers;
using System.Text.Json;
using System.Text.Json.Serialization;
using System.Threading;
using System.Threading.Tasks;

namespace NotchBase.AIQuota;

internal enum QuotaProvider { Kimi, DeepSeek, Codex, Custom }
internal enum QuotaUnit { CNY, USD, Percent, Requests, Tokens }
internal enum QuotaAuth { None, Bearer, ApiKey }
internal sealed record QuotaAccount(QuotaProvider Provider, string Url = "", string Field = "",
    QuotaUnit Unit = QuotaUnit.CNY, QuotaAuth Auth = QuotaAuth.None, string Alias = "", decimal? Threshold = null,
    string? Cipher = null, QuotaUnit? Low = null)
{
    [JsonIgnore]
    public string Source => Provider switch
    {
        QuotaProvider.Kimi => "Kimi Coding Plan",
        QuotaProvider.DeepSeek => "DeepSeek",
        QuotaProvider.Codex => "Codex",
        _ => "自定义 API"
    };

    [JsonIgnore]
    public string Display => Alias.Length > 0 ? Alias : Provider == QuotaProvider.Kimi ? "Kimi" : Source;

    [JsonIgnore]
    public QuotaAuth Authentication => Provider switch
    {
        QuotaProvider.Codex => QuotaAuth.None,
        QuotaProvider.Custom => Auth,
        _ => QuotaAuth.Bearer
    };

    public static bool ValidKey(string? key) => key is { Length: > 0 and <= 1024 } &&
        key.All(c => c is >= '!' and <= '~');

    [JsonIgnore]
    public string Endpoint => Provider switch
    {
        QuotaProvider.Codex => "codex",
        QuotaProvider.Kimi => "https://api.kimi.com/coding/v1/usages",
        QuotaProvider.DeepSeek => "https://api.deepseek.com/user/balance",
        QuotaProvider.Custom => Url,
        _ => throw new ArgumentOutOfRangeException()
    };

    public string? Validate()
    {
        if (Alias is not { Length: <= 16 } || Alias.Any(char.IsControl)) return "账户名称最多 16 个字符";
        if (Threshold < 0) return "请输入非负数或留空";
        if ((Provider is QuotaProvider.Codex or QuotaProvider.Kimi ||
             Provider == QuotaProvider.Custom && Unit == QuotaUnit.Percent) && Threshold > 100)
            return "请填写 0 到 100 之间的百分比";
        if (!Enum.IsDefined(Provider) || !Enum.IsDefined(Unit) || !Enum.IsDefined(Auth)) return "请选择服务和认证方式";
        if (Provider != QuotaProvider.Custom) return null;
        if (Url is not { Length: > 0 and <= 512 } || Url.IndexOfAny(['@', '?', '#', '\\']) >= 0 ||
            Url.Any(c => char.IsWhiteSpace(c) || char.IsControl(c)) ||
            !Uri.TryCreate(Url, UriKind.Absolute, out var uri) || uri.Scheme != Uri.UriSchemeHttps ||
            uri.Host.Length == 0 || uri.UserInfo.Length != 0 || !uri.IsWellFormedOriginalString())
            return "请填写 HTTPS 地址，去掉登录信息、查询参数和片段";
        if (Field is not { Length: > 0 and <= 128 } || Field.Split('.') is not { Length: <= 16 } parts ||
            parts.Any(part => part.Length == 0 || part.Any(c => !char.IsLetterOrDigit(c) && c is not ('_' or '-'))))
            return "请用点分隔字段或数组下标，例如 data.items.0.remaining";
        return null;
    }
}
internal sealed record QuotaValue(decimal Amount, QuotaUnit Unit, int? Minutes = null, long? ResetUnix = null)
{
    public string Display()
    {
        string format = Unit switch
        {
            QuotaUnit.CNY or QuotaUnit.USD => "0.00######",
            QuotaUnit.Percent => "0.##",
            _ => "0.####"
        };
        string number = Amount.ToString(format, CultureInfo.InvariantCulture);
        if (number.Length > 13 || Amount != 0 && decimal.Parse(number, CultureInfo.InvariantCulture) == 0)
            number = Amount.ToString("0.###E+0", CultureInfo.InvariantCulture);
        return Unit switch
        {
            QuotaUnit.CNY => "¥" + number,
            QuotaUnit.USD => "$" + number,
            QuotaUnit.Percent => Amount < 100 && number == "100" ? ">99.99%" : number + "%",
            QuotaUnit.Requests => number + " 次",
            _ => number + " Token"
        };
    }
}
internal sealed record QuotaResult(QuotaValue[] Values, string? Error = null, bool? ServiceAvailable = null)
{
    public bool RateLimited { get; init; }
    public QuotaValue? Primary => Values.FirstOrDefault()?.Unit == QuotaUnit.Percent
        ? Values.MinBy(value => value.Amount) : Values.FirstOrDefault();
    public static QuotaResult Failed(string message) => new([], message);
    public static QuotaResult Unavailable => Failed("服务暂未提供可用额度");
}

internal sealed class QuotaClient(HttpMessageHandler? handler = null, Func<ProcessStartInfo?>? command = null,
    TimeSpan? timeout = null) : IDisposable
{
    private readonly HttpClient http = new(handler ?? new SocketsHttpHandler
    {
        AllowAutoRedirect = false,
        UseCookies = false,
        PooledConnectionLifetime = TimeSpan.FromMinutes(5)
    }) { MaxResponseContentBufferSize = 256 * 1024, Timeout = Timeout.InfiniteTimeSpan };

    public async Task<QuotaResult> ReadAsync(QuotaAccount account, string? key, CancellationToken cancellation)
    {
        if (account.Validate() is { } problem) return QuotaResult.Failed(problem);
        using var deadline = CancellationTokenSource.CreateLinkedTokenSource(cancellation);
        deadline.CancelAfter(timeout ?? TimeSpan.FromSeconds(12));
        var token = deadline.Token;
        try
        {
            var result = account.Provider == QuotaProvider.Codex
                ? await Task.Run(() => QuotaCodex.ReadAsync(command ?? QuotaCodex.Locate, token), token).ConfigureAwait(false)
                : await QueryAsync(account, key, token).ConfigureAwait(false);
            token.ThrowIfCancellationRequested();
            return result;
        }
        catch (OperationCanceledException) when (!cancellation.IsCancellationRequested)
        { return QuotaResult.Failed("查询超时，请稍后刷新"); }
        catch (HttpRequestException error) when (error.HttpRequestError == HttpRequestError.ConfigurationLimitExceeded)
        { return QuotaResult.Failed("服务返回的内容过大"); }
        catch (Exception error) when (error is IOException or HttpRequestException)
        { return QuotaResult.Failed("连接失败，请检查网络"); }
    }

    private async Task<QuotaResult> QueryAsync(QuotaAccount account, string? key, CancellationToken cancellation)
    {
        using var request = new HttpRequestMessage(HttpMethod.Get, account.Endpoint);
        request.Headers.Accept.Add(new MediaTypeWithQualityHeaderValue("application/json"));
        if (account.Authentication != QuotaAuth.None && !QuotaAccount.ValidKey(key))
            return QuotaResult.Failed("请重新输入 API Key");
        if (account.Authentication == QuotaAuth.Bearer)
            request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", key);
        else if (account.Authentication == QuotaAuth.ApiKey)
            request.Headers.Add("X-API-Key", key);
        using var response = await http.SendAsync(request, cancellation).ConfigureAwait(false);
        if (!response.IsSuccessStatusCode)
            return QuotaResult.Failed((int)response.StatusCode switch
            {
                >= 300 and < 400 => "查询地址发生跳转，请使用最终地址",
                401 or 403 when account.Provider == QuotaProvider.Kimi => "请检查 Kimi Code API Key",
                401 or 403 => "认证失败，请检查 API Key",
                402 => "服务提示余额不足",
                404 => "请检查查询地址",
                429 => "查询频繁，请稍后刷新",
                _ => "服务暂时不可用，请稍后刷新"
            }) with { RateLimited = (int)response.StatusCode == 429 };
        try
        {
            using var json = JsonDocument.Parse(await response.Content.ReadAsByteArrayAsync(cancellation).ConfigureAwait(false));
            return account.Provider switch
            {
                QuotaProvider.Kimi => QuotaJson.ReadKimi(json.RootElement),
                QuotaProvider.DeepSeek => ReadDeepSeek(json.RootElement),
                QuotaProvider.Custom => ReadCustom(account, json.RootElement),
                _ => QuotaResult.Unavailable
            };
        }
        catch (JsonException) { return QuotaResult.Failed("服务返回的内容无法读取"); }
    }

    private static QuotaResult ReadCustom(QuotaAccount account, JsonElement item)
    {
        foreach (string segment in account.Field.Split('.'))
        {
            item = item.ValueKind == JsonValueKind.Array &&
                   int.TryParse(segment, NumberStyles.None, CultureInfo.InvariantCulture, out int index) &&
                   index < item.GetArrayLength() ? item[index] : item.Field(segment);
        }
        if (item.Number() is not decimal amount ||
            account.Unit == QuotaUnit.Percent && amount is < 0 or > 100 ||
            account.Unit is QuotaUnit.Requests or QuotaUnit.Tokens && amount < 0)
            return QuotaResult.Failed("请检查数值字段和单位");
        return new([new(amount, account.Unit)]);
    }

    private static QuotaResult ReadDeepSeek(JsonElement body)
    {
        if (body.ValueKind != JsonValueKind.Object || !body.TryGetProperty("is_available", out var state) ||
            state.ValueKind is not (JsonValueKind.True or JsonValueKind.False) ||
            !body.TryGetProperty("balance_infos", out var balances) || balances.ValueKind != JsonValueKind.Array)
            return QuotaResult.Unavailable;
        List<QuotaValue> values = [];
        foreach (var item in balances.EnumerateArray())
        {
            if (item.ValueKind != JsonValueKind.Object || !item.TryGetProperty("currency", out var currency) ||
                currency.ValueKind != JsonValueKind.String || currency.GetString() is not ("CNY" or "USD") ||
                !item.TryGetProperty("total_balance", out var total) || total.ValueKind != JsonValueKind.String ||
                !decimal.TryParse(total.GetString(), NumberStyles.AllowLeadingSign | NumberStyles.AllowDecimalPoint,
                    CultureInfo.InvariantCulture, out var amount)) continue;
            var unit = currency.GetString() == "CNY" ? QuotaUnit.CNY : QuotaUnit.USD;
            if (!values.Exists(row => row.Unit == unit)) values.Add(new(amount, unit));
        }
        return values.Count == 0 ? QuotaResult.Unavailable : new([.. values], ServiceAvailable: state.GetBoolean());
    }

    public void Dispose() => http.Dispose();
}
