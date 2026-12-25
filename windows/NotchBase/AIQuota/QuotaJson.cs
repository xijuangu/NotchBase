using System;
using System.Collections.Generic;
using System.Globalization;
using System.Text.Json;

namespace NotchBase.AIQuota;

internal static class QuotaJson
{
    public static JsonElement Field(this JsonElement item, string key) =>
        item.ValueKind == JsonValueKind.Object && item.TryGetProperty(key, out var value) ? value : default;

    public static decimal? Number(this JsonElement item) => item.ValueKind switch
    {
        JsonValueKind.Number when item.TryGetDecimal(out var amount) => amount,
        JsonValueKind.String when decimal.TryParse(item.GetString(), NumberStyles.Float, CultureInfo.InvariantCulture, out var amount) => amount,
        _ => null
    };

    public static QuotaResult ReadKimi(JsonElement body)
    {
        if (body.Field("error").ValueKind == JsonValueKind.Object) return QuotaResult.Unavailable;
        var usages = body.Field("usages");
        QuotaValue? Ratio(string name, string alternate, int? minutes)
        {
            var detail = usages.Field(name);
            if (detail.ValueKind != JsonValueKind.Object) detail = usages.Field(alternate);
            var ratio = detail.Field("used_ratio").Number() ?? detail.Field("usedRatio").Number();
            return ratio is >= 0 and <= 1
                ? new(100m * (1m - ratio.Value), QuotaUnit.Percent, minutes, Reset(detail)) : null;
        }

        var shortWindow = Ratio("limit_5h", "limit5h", 300);
        var week = Ratio("limit_7d", "limit7d", 10080);
        var monthly = Ratio("limit_month_total", "limitMonthTotal", null);
        // Monthly plans also include an unlabelled top-level usage. Only named windows have a known period.
        if (body.Field("limits") is { ValueKind: JsonValueKind.Array } limits)
        {
            foreach (var entry in limits.EnumerateArray())
            {
                var window = entry.Field("window");
                var unit = window.Field("timeUnit").ToString();
                if (unit.Length == 0) unit = window.Field("time_unit").ToString();
                var duration = window.Field("duration").Number();
                if (duration is not (> 0 and <= 10080)) continue;
                decimal? minutes = unit switch
                {
                    "TIME_UNIT_MINUTE" or "MINUTE" => duration,
                    "TIME_UNIT_HOUR" or "HOUR" => duration * 60,
                    "TIME_UNIT_DAY" or "DAY" => duration * 1440,
                    _ => null
                };
                if (minutes == 300) shortWindow = Reconcile(shortWindow, Count(entry.Field("detail"), 300));
                if (minutes == 10080) week = Reconcile(week, Count(entry.Field("detail"), 10080));
            }
        }
        List<QuotaValue> values = [];
        if (shortWindow != null) values.Add(shortWindow);
        if (week != null) values.Add(week);
        if (monthly != null) values.Add(monthly);
        return values.Count == 0 ? QuotaResult.Unavailable : new([.. values]);
    }

    // A zero used ratio can be a placeholder. A count from the previous reset
    // must never overwrite a newer window.
    private static QuotaValue? Reconcile(QuotaValue? ratio, QuotaValue? count) =>
        ratio is { Amount: 100m, ResetUnix: long current } && count is { ResetUnix: long previous } &&
        Math.Abs(current - previous) <= 2 ? count : ratio ?? count;

    private static QuotaValue? Count(JsonElement detail, int minutes)
    {
        var limit = detail.Field("limit").Number();
        if (limit is not > 0) return null;
        var remaining = detail.Field("remaining").Number();
        if (remaining == null && detail.Field("used").Number() is { } used && used >= 0 && used <= limit)
            remaining = limit - used;
        if (remaining is not >= 0 || remaining > limit) return null;
        return new(remaining.Value / limit.Value * 100m, QuotaUnit.Percent, minutes, Reset(detail));
    }

    private static long? Reset(JsonElement item)
    {
        var raw = item.Field("reset_time");
        if (raw.ValueKind != JsonValueKind.String) raw = item.Field("resetTime");
        return raw.ValueKind == JsonValueKind.String &&
            DateTimeOffset.TryParse(raw.GetString(), CultureInfo.InvariantCulture, DateTimeStyles.AssumeUniversal, out var reset)
                ? reset.ToUnixTimeSeconds() : null;
    }
}
