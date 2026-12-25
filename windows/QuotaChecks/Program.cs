using System.Globalization;
using System.Text.Json;
using NotchBase.AIQuota;

internal static partial class Program
{
    private const string SampleKey = "synthetic-fixture";

    private static void Check(bool condition, string expectation)
    {
        if (!condition) throw new InvalidOperationException(expectation);
    }

    private static async Task Main(string[] args)
    {
        if (args is ["--fixture", "app-server"])
        {
            await ServeCodex();
            return;
        }
        await DeepSeekBalances();
        await CodexWindows();
        await SharedContracts();
        await OnlySecureReads();
        await GatewayAuth();
        await ResponseSafety();
        await CodexFailures();
        await Deadline();
        await OfflineUntilConfigured();
        await ProtectedAccount();
        await RefreshPolicy();
        await FastRefresh();
        await ThresholdTransitions();
        await RecoverAfterFailure();
        await CancelLateResults();
        await CompactSelection();
        await ResetDeadline();
        await ManualWindowEnd();
        await AccountLimits();
        await CompactLabels();
        Console.WriteLine("AI quota checks passed");
    }

    private static async Task DeepSeekBalances()
    {
        using var service = new QuotaClient(new Gateway(request =>
        {
            Check(request.RequestUri?.AbsoluteUri == "https://api.deepseek.com/user/balance" &&
                  request.Headers.Authorization?.ToString() == "Bearer " + SampleKey, "DeepSeek uses the balance API");
            return Json("""{"is_available":false,"balance_infos":[{"currency":"CNY","total_balance":"0.00","granted_balance":"2"},{"currency":"USD","total_balance":"0.00091"}]}""");
        }));
        var result = await service.ReadAsync(new(QuotaProvider.DeepSeek), SampleKey, default);
        Check(result.ServiceAvailable == false &&
              result.Values.SequenceEqual([new QuotaValue(0m, QuotaUnit.CNY), new QuotaValue(.00091m, QuotaUnit.USD)]),
              "DeepSeek keeps each total and service availability separate");
    }

    private static async Task CodexWindows()
    {
        const string answer = """
            {"id":2,"result":{"rateLimitsByLimitId":{"codex":{"primary":{"usedPercent":25,"windowDurationMins":300,"resetsAt":2000000000},"secondary":{"usedPercent":100,"windowDurationMins":10080}}},"rateLimits":{"primary":{"usedPercent":99}}}}
            """;
        using var service = new QuotaClient(new Gateway(_ => throw new Exception("Codex uses its CLI")), () => Cli(answer));
        var result = await service.ReadAsync(new(QuotaProvider.Codex), null, default);
        Check(result.Values.SequenceEqual([new QuotaValue(75m, QuotaUnit.Percent, 300, 2000000000),
                                           new QuotaValue(0m, QuotaUnit.Percent, 10080)]),
              "Codex shows each reported window, ignores unrelated messages and never duplicates the legacy window");
    }

    private static async Task SharedContracts()
    {
        using var file = JsonDocument.Parse(File.ReadAllBytes(Path.Combine(AppContext.BaseDirectory, "ai-quota.json")));
        foreach (var fixture in file.RootElement.GetProperty("cases").EnumerateArray())
        {
            string id = fixture.GetProperty("id").GetString()!;
            string source = fixture.GetProperty("provider").GetString()!;
            var provider = Enum.Parse<QuotaProvider>(source, true);
            var account = provider == QuotaProvider.Custom
                ? new QuotaAccount(provider, Url: "https://gateway.example/quota",
                      Field: fixture.GetProperty("path").GetString()!,
                      Unit: Enum.Parse<QuotaUnit>(fixture.GetProperty("unit").GetString()!, true))
                : new QuotaAccount(provider);
            string body = fixture.GetProperty("body").GetRawText();
            using var service = new QuotaClient(new Gateway(request =>
            {
                if (source == "kimi")
                    Check(request.RequestUri?.AbsoluteUri == "https://api.kimi.com/coding/v1/usages" &&
                          request.Headers.Accept.ToString() == "application/json" &&
                          request.Headers.Authorization?.ToString() == "Bearer " + SampleKey,
                          "Kimi Coding Plan queries the authorized subscription endpoint");
                if (source == "custom")
                    Check(request.RequestUri?.AbsoluteUri == "https://gateway.example/quota" &&
                          request.Headers.Authorization == null && !request.Headers.Contains("X-API-Key"),
                          "Anonymous gateway requests include no credentials");
                return Json(body);
            }), () => Cli(body));
            var result = await service.ReadAsync(account, provider == QuotaProvider.Codex ? null : SampleKey, default);
            var expected = fixture.GetProperty("expected").EnumerateArray().Select(item => new QuotaValue(
                decimal.Parse(item.GetProperty("value").GetString()!, CultureInfo.InvariantCulture),
                Enum.Parse<QuotaUnit>(item.GetProperty("unit").GetString()!, true),
                item.TryGetProperty("minutes", out var duration) ? duration.GetInt32() : null,
                item.TryGetProperty("resetUnix", out var reset) ? reset.GetInt64() : null)).ToArray();
            Check(result.Values.SequenceEqual(expected) && (result.Error != null) == (expected.Length == 0),
                  $"Shared service example {id}");
        }
    }

    private static async Task OnlySecureReads()
    {
        var safe = new QuotaAccount(QuotaProvider.Custom, "https://gateway.example/usage", "data.remaining");
        using var service = new QuotaClient(new Gateway(_ => throw new InvalidOperationException("An unsafe request reached transport")));
        foreach (var invalid in new[]
        {
            safe with { Url = "http://gateway.example/usage" },
            safe with { Url = "https://login:pass@gateway.example/usage" },
            safe with { Url = "https://gateway.example/query?key=bad" },
            safe with { Url = "https://gateway.example/path#token" },
            safe with { Url = "https://gateway.example\\@other.example" },
            safe with { Field = "invalid..path" }, safe with { Field = "items[-1]" },
            safe with { Field = "items.*" }, safe with { Field = new string('a', 500) }
        })
        {
            var failed = await service.ReadAsync(invalid, SampleKey, default);
            Check(failed.Error is { Length: > 0 } && failed.Values.Length == 0,
                  "Invalid endpoint and field settings are rejected before network use");
        }
    }

    private static async Task GatewayAuth()
    {
        foreach (var mode in new[] { QuotaAuth.None, QuotaAuth.Bearer, QuotaAuth.ApiKey })
        {
            var account = new QuotaAccount(QuotaProvider.Custom, "https://gateway.example/usage", "remaining", Auth: mode);
            using var service = new QuotaClient(new Gateway(request =>
            {
                Check(request.Headers.Authorization?.ToString() == (mode == QuotaAuth.Bearer ? "Bearer " + SampleKey : null)
                    && (request.Headers.TryGetValues("X-API-Key", out var keys) ? keys.Single() : null)
                       == (mode == QuotaAuth.ApiKey ? SampleKey : null),
                    "Only the selected header is sent to the configured endpoint");
                return Json("""{"remaining":"0"}""");
            }));
            var result = await service.ReadAsync(account, SampleKey, default);
            Check(result.Values.Single().Amount == 0m, "Authenticated reads keep zero");
            if (mode == QuotaAuth.None) continue;
            foreach (var invalid in new string?[] { null, "", "a\r\nb", "  ", "不允许非英文密钥", new string('x', 2049) })
            {
                var failed = await service.ReadAsync(account, invalid, default);
                Check(failed.Error != null, "Reject an invalid credential before sending the request");
            }
        }
    }

    private static async Task ResponseSafety()
    {
        const string plausible = """{"is_available":true,"balance_infos":[{"currency":"USD","total_balance":"1"}]}""";
        foreach (int status in new[] { 301, 302, 307, 401, 402, 404, 429, 502, 503 })
        {
            using var service = new QuotaClient(new Gateway(_ =>
            {
                var response = Json(plausible);
                response.StatusCode = (System.Net.HttpStatusCode)status;
                response.Headers.Location = new Uri("https://elsewhere.example/" + SampleKey);
                response.ReasonPhrase = SampleKey;
                return response;
            }));
            var result = await service.ReadAsync(new(QuotaProvider.DeepSeek), SampleKey, default);
            Check(result.Error is { Length: > 0 } error && !error.Contains(SampleKey) && result.Values.Length == 0,
                  "Failed or redirected requests show no untrusted text or apparent credit");
        }
        foreach (var body in new[] { SampleKey, plausible + new string(' ', 270000) })
        {
            using var service = new QuotaClient(new Gateway(_ => Json(body)));
            var result = await service.ReadAsync(new(QuotaProvider.DeepSeek), SampleKey, default);
            Check(result.Error != null && result.Values.Length == 0, "Non-JSON and oversized replies are rejected");
        }
        using var offline = new QuotaClient(new Gateway(_ => throw new HttpRequestException(SampleKey)));
        var failure = await offline.ReadAsync(new(QuotaProvider.DeepSeek), SampleKey, default);
        Check(failure.Error is { Length: > 0 } message && !message.Contains(SampleKey),
              "Offline errors show no private information");
    }

    private static async Task CodexFailures()
    {
        foreach (string reply in new[] { """{"id":2,"error":{"message":"synthetic-fixture"}}""",
            """{"id":2,"result":{}}""", """{"id":2,"result":{"rateLimits":null}}""", SampleKey, "oversized" })
        {
            using var service = new QuotaClient(new Gateway(_ => throw new Exception()), () => Cli(reply));
            var result = await service.ReadAsync(new(QuotaProvider.Codex), null, default);
            Check(result.Error is { Length: > 0 } message && !message.Contains(SampleKey) && result.Values.Length == 0,
                  "CLI login, missing limits, malformed and oversized output produce safe errors");
            if (reply.Contains("\"result\""))
                Check(result.Error?.Contains("/status") == true, "An empty Codex reply suggests an account check");
        }
        using var unavailable = new QuotaClient(new Gateway(_ => throw new Exception()), () => null);
        var missing = await unavailable.ReadAsync(new(QuotaProvider.Codex), null, default);
        Check(missing.Error?.Contains("安装") == true, "Missing Codex shows installation guidance");
    }

    private static async Task Deadline()
    {
        using var stalled = new QuotaClient(new Hanging(), () => Cli("wait"), timeout: TimeSpan.FromMilliseconds(700));
        var started = System.Diagnostics.Stopwatch.StartNew();
        foreach (var provider in new[] { QuotaProvider.Codex, QuotaProvider.DeepSeek })
        {
            var result = await stalled.ReadAsync(new(provider), provider == QuotaProvider.Codex ? null : SampleKey, default);
            Check(result.Error?.Contains("超时") == true && result.Values.Length == 0,
                  "Network and CLI requests stop on deadline");
        }
        Check(started.Elapsed < TimeSpan.FromSeconds(4), "A sleeping process cannot hold up the next account");
    }

    private sealed class Hanging : HttpMessageHandler
    {
        protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token)
        {
            await Task.Delay(Timeout.Infinite, token);
            throw new InvalidOperationException();
        }
    }

    private static async Task OfflineUntilConfigured()
    {
        var host = new Host();
        using var session = host.Connect(new Gateway(_ => throw new Exception("Unexpected network")));
        await session.TickAsync(visible: true);
        await session.TickAsync(visible: false);
        Check(session.Entries.Count == 0 && session.Next == null && host.Data.Count == 0,
              "An unconfigured module schedules no timer, starts offline and leaves preferences alone");
    }

    private static async Task ProtectedAccount()
    {
        var host = new Host();
        var account = new QuotaAccount(QuotaProvider.Custom, "https://gateway.example/quota", "remaining",
            QuotaUnit.CNY, QuotaAuth.Bearer, Alias: "Work");
        var transport = new Gateway(request =>
        {
            Check(request.RequestUri?.Host == "gateway.example" &&
                  request.Headers.Authorization?.Parameter == SampleKey, "Only the original gateway receives its secret");
            return Json("""{"remaining":88}""");
        });
        using (var session = host.Connect(transport))
        {
            Check(session.Save(null, account with { Field = SampleKey }, SampleKey) != null &&
                  host.Data.Count == 0, "A credential pasted into the result field must not be stored in preferences");
            Check(session.Save(null, account, SampleKey) == null, "A user can add an account");
            Check(session.Save(0, account with { Field = SampleKey }, null) != null,
                  "Reusing an existing credential cannot persist it as a plaintext field");
            Check(host.Data.Values.All(value => !value.Contains(SampleKey)), "Settings contain no plaintext key");
            Check(session.Save(0, account with { Url = "https://elsewhere.example/quota" }, null) != null &&
                  session.Save(0, account with { Auth = QuotaAuth.ApiKey }, null) != null,
                  "Changing endpoint or authentication requires new consent and key");
        }
        using var reopened = host.Connect(transport);
        await reopened.TickAsync(visible: true);
        Check(reopened.Entries.Single().Result?.Values.Single().Amount == 88, "Reopening resolves the original key");
        Check(reopened.Disconnect(0) && host.Data.Count == 0 && reopened.Entries.Count == 0,
              "Disconnect removes the saved key and account together");
    }

    private static async Task RefreshPolicy()
    {
        var host = new Host();
        int balance = 0;
        using var session = host.Connect(new Gateway(_ => Json($$"""{"value":{{++balance}}}""")));
        var account = new QuotaAccount(QuotaProvider.Custom, "https://gateway.example/quota", "value");
        session.Save(null, account, null);
        var entry = session.Entries.Single();
        await session.TickAsync(false);
        Check(entry.Result == null && session.Next == null, "Hidden accounts wait to become visible");
        await session.TickAsync(true);
        host.Now = host.Now.AddMinutes(14);
        await session.TickAsync(true);
        Check(entry.Result?.Values[0].Amount == 1 && session.Next == host.Now.AddMinutes(1),
              "Showing the same card does not bypass the default interval");
        await session.TickAsync(false);
        host.Now = host.Now.AddHours(1);
        await session.TickAsync(false);
        Check(session.Next == null && entry.Result?.Values[0].Amount == 1, "Hidden status schedules no passive polling");
        await session.TickAsync(true);
        Check(entry.Result?.Values[0].Amount == 2, "An expired result refreshes upon return");
        Check(session.Configure(0, false), "Manual refresh can be selected");
        host.Now = host.Now.AddDays(1);
        await session.TickAsync(true);
        Check(session.Next == null && entry.Result?.Values[0].Amount == 2, "Manual mode schedules no reads");
        await session.TickAsync(true, manual: true);
        Check(entry.Result?.Values[0].Amount == 3 && entry.Updated == host.Now,
              "Manual refresh works immediately and timestamps the result");
    }

    private static async Task FastRefresh()
    {
        var host = new Host();
        host.Data["options"] = """{"Minutes":5,"Rotate":false,"Selected":0}""";
        int reads = 0;
        using var session = host.Connect(new Gateway(_ => ++reads == 2
            ? new HttpResponseMessage(System.Net.HttpStatusCode.TooManyRequests) : Json("""{"value":22}""")));
        Check(session.RefreshSeconds == 300, "Older profiles retain their minute interval");
        Check(session.Width == QuotaWidth.Automatic && session.Configure(300, false, QuotaWidth.Compact),
            "Use automatic sizing until a preference is saved");
        session.Save(null, new(QuotaProvider.Custom, "https://gateway.example/quota", "value"), null);
        foreach (int seconds in new[] { 0, 30, 60, 120, 180, 300, 600, 900, 1800, 3600, 15 })
        {
            Check(session.Configure(seconds, false), "Save a supported refresh interval");
            using var restored = host.Connect(new Gateway(_ => throw new InvalidOperationException()));
            Check(restored.RefreshSeconds == seconds && restored.Entries.Count == 1 && restored.Width == QuotaWidth.Compact,
                "Restore seconds, width and accounts");
        }
        Check(!session.Configure(-1, false), "Reject invalid refresh intervals");
        await session.TickAsync(true);
        Check(session.Next == host.Now.AddSeconds(15), "Fast refresh is scheduled in seconds");
        host.Now = host.Now.AddSeconds(14);
        await session.TickAsync(true);
        Check(reads == 1, "Do not request early");
        host.Now = host.Now.AddSeconds(1);
        await session.TickAsync(true);
        Check(reads == 2 && session.Next == host.Now.AddMinutes(5), "Slow automatic requests after rate limiting");
        await session.TickAsync(true, manual: true);
        Check(reads == 3 && session.Next == host.Now.AddSeconds(15), "A successful retry restores the interval");
    }

    private static async Task ThresholdTransitions()
    {
        var host = new Host();
        var values = new Queue<int>([5, 4, 10, 11, 17, 8]);
        var account = new QuotaAccount(QuotaProvider.Custom, "https://gateway.example/quota", "balance", Threshold: 10m);
        var notices = new List<bool>();
        QuotaSession Start()
        {
            var session = host.Connect(new Gateway(_ => Json($$"""{"balance":{{values.Dequeue()}}}""")));
            session.Alert += (_, low) => notices.Add(low);
            return session;
        }
        using (var connected = Start())
        {
            connected.Save(null, account, null);
            await connected.TickAsync(false);
            Check(connected.Next == host.Now.AddMinutes(15) && notices.SequenceEqual([true]),
                  "Only accounts with an explicit threshold refresh while hidden and warn once");
        }
        using var reopened = Start();
        for (var i = 0; i < 5; i++)
        {
            host.Now = host.Now.AddMinutes(15);
            await reopened.TickAsync(false);
        }
        Check(notices.SequenceEqual([true, false, true]),
              "Restarted accounts preserve the low latch, recover once above the threshold and warn on the next crossing");
        reopened.Configure(0, false);
        Check(reopened.Next == null, "Manual mode also suspends background threshold checks");
    }

    private static async Task RecoverAfterFailure()
    {
        var host = new Host();
        var readings = new Queue<string>(["""{"balance":5}""", "offline", """{"balance":0}"""]);
        using var session = host.Connect(new Gateway(_ => Json(readings.Dequeue())));
        session.Save(null, new(QuotaProvider.Custom, "https://gateway.example/quota", "balance"), null);
        await session.TickAsync(true);
        var entry = session.Entries.Single();
        var success = host.Now;
        host.Now = host.Now.AddMinutes(15);
        await session.TickAsync(true);
        Check(entry.Error != null && entry.Updated == success && entry.Result?.Primary?.Amount == 5 &&
              session.Next == host.Now.AddMinutes(15),
              "A failed refresh keeps the old reading and timestamp without immediate retry");
        host.Now = host.Now.AddMinutes(15);
        await session.TickAsync(true);
        Check(entry.Error == null && entry.Updated == host.Now && entry.Result?.Primary?.Amount == 0,
              "A fresh zero clears the warning and replaces old data");
    }

    private static async Task CancelLateResults()
    {
        foreach (string stop in new[] { "disconnect", "replace", "disable" })
        {
            var host = new Host();
            var remote = new Deferred();
            using var session = host.Connect(remote);
            var account = new QuotaAccount(QuotaProvider.Custom, "https://gateway.example/quota", "balance", Threshold: 10m);
            session.Save(null, account, null);
            int alerts = 0;
            session.Alert += (_, _) => alerts++;
            var reading = session.TickAsync(true);
            var duplicate = session.TickAsync(true, manual: true);
            Check(remote.Count == 1, "Overlapping refresh actions share one request");
            if (stop == "disconnect") session.Disconnect(0);
            if (stop == "replace") session.Save(0, account with { Field = "next" }, null);
            if (stop == "disable") session.Dispose();
            Check(remote.Cancellation.IsCancellationRequested, "Disconnect, change and deactivate cancel work");
            var saved = host.Data.ToArray();
            remote.Pending.SetResult(Json("""{"balance":1}"""));
            await Task.WhenAll(reading, duplicate);
            Check(alerts == 0 && saved.SequenceEqual(host.Data) && session.Entries.All(item => item.Result == null),
                  "A late reply cannot overwrite settings, restore a removed account or display stale data");
        }
    }

    private static async Task CompactSelection()
    {
        var host = new Host();
        using (var session = host.Connect(new Gateway(_ => Json("""{"a":10,"b":5}"""))))
        {
            var account = new QuotaAccount(QuotaProvider.Custom, "https://gateway.example/quota", "a");
            session.Save(null, account, null);
            session.Save(null, account with { Field = "b" }, null);
            await session.TickAsync(true);
            Check(session.Selected?.Slot == 0 && session.Select(1) && session.Selected?.Result?.Primary?.Amount == 5,
                  "Clicking an account chooses its compact indicator");
            session.Configure(900, true);
            await session.TickAsync(true);
            Check(session.Next == host.Now.AddSeconds(10), "Visible rotation waits ten seconds");
            host.Now = host.Now.AddSeconds(10);
            await session.TickAsync(true);
            Check(session.Selected?.Slot == 0, "Rotation advances in account order");
            await session.TickAsync(false);
            host.Now = host.Now.AddMinutes(2);
            await session.TickAsync(false);
            Check(session.Next == null && session.Selected?.Slot == 0, "Hidden modules do not rotate");
        }
        using var reopened = host.Connect(new Gateway(_ => throw new Exception("Unexpected read")));
        Check(reopened.Selected?.Slot == 1 && reopened.Rotate,
              "The last explicit choice survives rotation and restart");
        Check(reopened.Disconnect(1) && reopened.Selected?.Slot == 0 && !reopened.Rotate,
              "Removing a selected account falls back to one stable remaining account");
        Check(reopened.Save(null, new(QuotaProvider.Custom, "https://example.test", "c"), null) == null,
              "A new account can reuse the disconnected account's slot");
        using var again = host.Connect(new Gateway(_ => throw new Exception("Unexpected read")));
        Check(again.Selected?.Slot == 0 && !again.Rotate, "A reused slot does not inherit selection on restart");
    }

    private static async Task ManualWindowEnd()
    {
        var host = new Host();
        var reset = host.Now.AddMinutes(2);
        int calls = 0;
        string body = $$$$"""{"usages":{"limit_5h":{"used_ratio":0.3,"reset_time":"{{{{reset:O}}}}"}}}""";
        using var session = host.Connect(new Gateway(_ => { calls++; return Json(body); }));
        session.Configure(0, false);
        session.Save(null, new(QuotaProvider.Kimi), SampleKey);
        await session.TickAsync(true, manual: true);
        Check(session.Next == reset && calls == 1, "Wake the manual indicator at reset time without polling");
        host.Now = reset;
        await session.TickAsync(true);
        Check(session.Next == null && calls == 1 && session.Selected?.Compact(host.Now) == "待刷新",
              "The stale indicator drops its old value without reading the account");
    }

    private static async Task ResetDeadline()
    {
        var host = new Host();
        var reset = host.Now.AddMinutes(2);
        string answer = $$$$"""{"usages":{"limit_5h":{"used_ratio":0.1},"limit_month_total":{"used_ratio":0.8,"reset_time":"{{{{reset:O}}}}"}}}""";
        using var session = host.Connect(new Gateway(_ => Json(answer)));
        session.Save(null, new(QuotaProvider.Kimi), SampleKey);
        await session.TickAsync(true);
        Check(session.Selected?.Result?.Primary?.Amount == 20m && session.Next == reset,
              "The tightest window drives the indicator and reset triggers one refresh");
        host.Now = reset;
        await session.TickAsync(true);
        Check(session.Selected?.IsExpired(host.Now) == true && session.Next == reset.AddMinutes(15),
              "A service waiting to roll over cannot cause a polling loop or display stale progress as current");
        var later = reset.AddMinutes(2);
        answer = $$$$"""{"usages":{"limit_5h":{"used_ratio":0.2,"reset_time":"{{{{reset:O}}}}"},"limit_month_total":{"used_ratio":0.4,"reset_time":"{{{{later:O}}}}"}}}""";
        await session.TickAsync(true, manual: true);
        Check(session.Next == later, "A stale result still schedules the next distinct future window");
    }

    private static async Task AccountLimits()
    {
        var host = new Host();
        using var session = host.Connect(new Gateway(_ => throw new Exception()));
        Check(session.Save(null, new(QuotaProvider.Codex), null) == null &&
              session.Save(null, new(QuotaProvider.Codex, Alias: "duplicate"), null) != null,
              "Only one account can follow the local Codex login");
        for (int index = 0; index < 5; index++)
            Check(session.Save(null, new(QuotaProvider.DeepSeek), SampleKey) == null, "Additional accounts are accepted");
        Check(session.Entries.Select(row => row.Name).Distinct().Count() == 6 &&
              session.Save(null, new(QuotaProvider.Kimi), SampleKey) != null,
              "A maximum of six accounts with distinct display names");
        session.Select(2);
        session.Configure(300, true);
        session.Select(3);
        Check(!session.Rotate && session.Selected?.Slot == 3, "Selecting a card row pins the chosen account");
    }

    private static async Task CompactLabels()
    {
        var host = new Host();
        var values = new Queue<string>(["""{"available":0.00091}""", "offline", """{"available":0}"""]);
        using var session = host.Connect(new Gateway(_ => Json(values.Dequeue())));
        session.Save(null, new(QuotaProvider.Custom, "https://gateway.example/quota", "available", QuotaUnit.USD), null);
        await session.TickAsync(true);
        var row = session.Selected!;
        Check(row.Compact(host.Now) == "$0.00091", "Small balances remain distinguishable from zero");
        await session.TickAsync(true, manual: true);
        Check(row.Compact(host.Now) == "待刷新", "A failed request labels stale status in the compact indicator");
        await session.TickAsync(true, manual: true);
        Check(row.Compact(host.Now) == "$0.00", "A confirmed zero is displayed with its currency");
    }

    private static HttpResponseMessage Json(string body) => new() { Content = new StringContent(body) };

    private sealed class Gateway(Func<HttpRequestMessage, HttpResponseMessage> serve) : HttpMessageHandler
    {
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token) =>
            Task.FromResult(serve(request));
    }
}
