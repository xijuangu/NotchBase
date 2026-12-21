using System.Globalization;

namespace NotchBase.Core;

public static class WorldClock
{
    public static (string Day, string Time) At(DateTimeOffset local, TimeZoneInfo zone)
    {
        // Compare calendar dates at the same instant, including both current UTC offsets.
        var there = TimeZoneInfo.ConvertTime(local, zone);
        var day = (there.Date - local.Date).Days switch
        {
            < -1 => "前天", -1 => "昨天", 0 => "今天", 1 => "明天", _ => "后天"
        };
        return (day, there.ToString("HH:mm", CultureInfo.InvariantCulture));
    }
}
