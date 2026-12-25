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

    private sealed record Window(decimal Percent, DateTimeOffset? End)
    {
        public QuotaValue ToValue(int? minutes) => new(Percent, QuotaUnit.Percent, minutes, End?.ToUnixTimeSeconds());
    }

    public static QuotaResult ReadKimi(JsonElement body)
    {
        if (body.Field("error").ValueKind == JsonValueKind.Object) return QuotaResult.Unavailable;
        var usages = body.Field("usages");
        Window? Ratio(string name, string alternate)
        {
            var detail = usages.Field(name);
            if (detail.ValueKind != JsonValueKind.Object) detail = usages.Field(alternate);
            var ratio = detail.Field("used_ratio").Number() ?? detail.Field("usedRatio").Number();
            return ratio is >= 0 and <= 1
                ? new(100m * (1m - ratio.Value), Reset(detail)) : null;
        }

        var periods = new SortedDictionary<int, Window>();
        // Monthly plans also include an unlabelled top-level usage. Only named windows have a known period.
        if (body.Field("limits") is { ValueKind: JsonValueKind.Array } limits)
        {
            foreach (var entry in limits.EnumerateArray())
            {
                var window = entry.Field("window");
                var unit = window.Field("timeUnit").ToString();
                if (unit.Length == 0) unit = window.Field("time_unit").ToString();
                var duration = window.Field("duration").Number();
                if (duration is not (> 0 and <= 527040)) continue;
                decimal? minutes = unit switch
                {
                    "TIME_UNIT_MINUTE" or "MINUTE" => duration,
                    "TIME_UNIT_HOUR" or "HOUR" => duration * 60,
                    "TIME_UNIT_DAY" or "DAY" => duration * 1440,
                    _ => null
                };
                if (minutes is not (>= 1 and <= 527040) || minutes != decimal.Truncate(minutes.Value)) continue;
                if (Count(entry.Field("detail")) is { } count) periods.TryAdd((int)minutes, count);
                if (periods.Count > 16) return QuotaResult.Unavailable;
            }
        }
        void ApplyRatio(int minutes, Window? ratio)
        {
            if (ratio == null) return;
            // Compare before rounding to seconds. Only the same period can correct a placeholder zero.
            if (ratio.Percent == 100 && ratio.End is { } current && periods.TryGetValue(minutes, out var count) &&
                count.End is { } previous && Math.Abs((current - previous).TotalSeconds) <= 2) return;
            periods[minutes] = ratio;
        }
        ApplyRatio(300, Ratio("limit_5h", "limit5h"));
        // Monthly plans can include obsolete weekly fields as well.
        bool IsWindow(string name) => usages.Field(name).ValueKind == JsonValueKind.Object;
        if (IsWindow("limit_month_total") || IsWindow("limitMonthTotal") ||
            IsWindow("limit_month_code") || IsWindow("limitMonthCode")) periods.Remove(10080);
        else ApplyRatio(10080, Ratio("limit_7d", "limit7d"));
        List<QuotaValue> values = [];
        foreach (var (minutes, period) in periods) values.Add(period.ToValue(minutes));
        if (Ratio("limit_month_total", "limitMonthTotal") is { } monthly) values.Add(monthly.ToValue(null));
        return values.Count == 0 ? QuotaResult.Unavailable : new([.. values]);
    }

    private static Window? Count(JsonElement detail)
    {
        var limit = detail.Field("limit").Number();
        if (limit is not > 0) return null;
        var remaining = detail.Field("remaining").Number();
        if (remaining == null && detail.Field("used").Number() is { } used && used >= 0 && used <= limit)
            remaining = limit - used;
        if (remaining is not >= 0 || remaining > limit) return null;
        return new(remaining.Value / limit.Value * 100m, Reset(detail));
    }

    private static DateTimeOffset? Reset(JsonElement item)
    {
        var raw = item.Field("reset_time");
        if (raw.ValueKind != JsonValueKind.String) raw = item.Field("resetTime");
        return raw.ValueKind == JsonValueKind.String &&
            DateTimeOffset.TryParse(raw.GetString(), CultureInfo.InvariantCulture, DateTimeStyles.AssumeUniversal, out var reset)
                ? reset : null;
    }
}
