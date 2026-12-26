using System;
using System.Globalization;
using System.Linq;

namespace NotchBase.SDK;

/// <summary>Available on the UI thread while a module is active.</summary>
public interface ICompactNoticeHost
{
    /// <summary>Returns null for inactive or muted modules and invalid content.</summary>
    /// <remarks>In 2.9+, a progress fraction on either side implies Progress. Otherwise this posts a Result.</remarks>
    ICompactNoticeTicket? Post(CompactNotice notice);
}

/// <summary>Optional 2.9+ context for modules declaring compactNotices.</summary>
public interface ICompactNoticeDelivery : ICompactNoticeHost
{
    /// <summary>Progress is temporary. Results also appear in recent notifications for this session.</summary>
    ICompactNoticeTicket? Post(CompactNotice notice, NoticeKind kind);
}

public enum NoticeKind { Progress, Result }

public interface ICompactNoticeTicket
{
    Guid Id { get; }
    bool Update(NoticeSide side, string? value = null, double? progress = null);
    bool Cancel();
}

public enum NoticeSide { Left, Right }
public enum NoticeIcon { Download, Check, Warning, Timer, Info }

public sealed record NoticeSegment(NoticeIcon? Icon = null, string? Text = null,
    string? Value = null, double? Progress = null)
{
    private static readonly char[] LineBreaks = ['\r', '\n', '\t', '\v', '\f', '\u0085', '\u2028', '\u2029'];
    public string? Text { get; init; } = SingleLine(Text);
    public string? Value { get; init; } = Value?.Trim();

    private static string? SingleLine(string? value)
    {
        if (string.IsNullOrWhiteSpace(value)) return null;
        return string.Join(" ", value.Split(LineBreaks, StringSplitOptions.RemoveEmptyEntries)).Trim();
    }

    internal bool Valid => (!Icon.HasValue || Enum.IsDefined(Icon.Value)) &&
        (Progress is null or (>= 0 and <= 1)) &&
        (Value == null || (Value.Any(char.IsDigit) && Value.IndexOfAny(LineBreaks) < 0 &&
            new StringInfo(Value).LengthInTextElements <= 12)) &&
        (Text == null || (!string.IsNullOrWhiteSpace(Text) && Text.IndexOfAny(LineBreaks) < 0)) &&
        (Icon != null || Text != null || Value != null || Progress != null);

    public string? IconLabel => Icon switch
    {
        NoticeIcon.Download => "下载",
        NoticeIcon.Check => "完成",
        NoticeIcon.Warning => "警告",
        NoticeIcon.Timer => "计时",
        NoticeIcon.Info => "提示",
        _ => null
    };

    internal string Label
    {
        get
        {
            var percent = Progress is double p && p >= 0 && p <= 1
                ? Math.Round(p * 100, MidpointRounding.AwayFromZero) + "%" : null;
            return string.Join("，", new[] { Text ?? IconLabel, Value, Value == percent ? null : percent }
                .Where(s => !string.IsNullOrEmpty(s)));
        }
    }
}

public sealed record CompactNotice(NoticeSegment? Left = null, NoticeSegment? Right = null)
{
    public bool IsValid => (Left != null || Right != null) && Left?.Valid != false && Right?.Valid != false;

    public string AccessibilityLabel => string.Join("，", new[] { Left?.Label, Right?.Label }
        .Where(s => !string.IsNullOrEmpty(s)));

    public CompactNotice? Updating(NoticeSide side, string? value, double? progress)
    {
        var segment = side == NoticeSide.Left ? Left : Right;
        if (segment == null || !Enum.IsDefined(side) || (value == null && progress == null)) return null;
        var next = segment with { Value = value?.Trim() ?? segment.Value, Progress = progress ?? segment.Progress };
        if (!next.Valid) return null;
        return side == NoticeSide.Left ? this with { Left = next } : this with { Right = next };
    }
}
