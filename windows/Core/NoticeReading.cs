using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;

namespace NotchBase.Core;

public readonly record struct NoticeFrame(string Text, double Offset, long? NextPageAt = null);

/// Times are measured in visible milliseconds since the notice became readable.
/// Keep this plan when a surface is temporarily hidden. It retains no UI objects.
public sealed class NoticeReading
{
    private const long Lead = 500, Tail = 700, PageTime = 1600;
    private const double MillisecondsPerDip = 25;
    private readonly string text;
    private readonly double width, fullWidth, origin;
    private readonly long startAt;
    private readonly List<(int Index, string Text)> pages = [];
    public double Distance { get; }
    public bool Overflows => fullWidth > width;
    public long MotionStart => Math.Max(Lead, startAt);
    public long MotionEnd { get; }
    public long Duration { get; }

    public static NoticeReading Plan(string text, double width, Func<string, double> measure,
        bool reduceMotion, NoticeReading? previous = null, long elapsed = 0)
    {
        double measured = measure(text);
        if (previous?.text != text) previous = null;
        if (previous != null && previous.width == width && previous.fullWidth == measured &&
            (previous.pages.Count > 0) == (reduceMotion && measured > width)) return previous;
        return new(text, width, measured, measure, reduceMotion, previous, elapsed);
    }

    private NoticeReading(string text, double width, double measured, Func<string, double> measure,
        bool reduceMotion, NoticeReading? previous, long elapsed)
    {
        this.text = text;
        this.width = width;
        fullWidth = measured;
        startAt = previous == null ? 0 : elapsed;
        double overflow = Math.Max(0, measured - width);
        if (overflow == 0)
        {
            Duration = previous?.Overflows == true
                ? Math.Max(3000, elapsed + (reduceMotion ? PageTime : Tail))
                : previous?.Duration ?? 3000;
            return;
        }

        double offset = previous?.At(elapsed).Offset ?? 0;
        // A title uses a different font size. Rebase the read prefix on
        // the new text metrics before resuming or finding the next page.
        if (offset > 0 && previous is { fullWidth: > 0 }) offset *= measured / previous.fullWidth;
        int index = previous?.pages.Count > 0 ? previous.pages[previous.Page(elapsed)].Index : 0;
        if (reduceMotion)
        {
            var boundaries = StringInfo.ParseCombiningCharacters(text).Append(text.Length).ToArray();
            int start = Array.BinarySearch(boundaries, index);
            if (offset > 0)
                start = LastFit(0, offset, end => measure(text[..boundaries[end]]), boundaries.Length - 1);
            while (start < boundaries.Length - 1)
            {
                string Slice(int end) => text[boundaries[start]..boundaries[end]];
                // Keep at least one complete grapheme even on a very narrow display.
                int end = LastFit(start + 1, width, pos => measure(Slice(pos)), boundaries.Length);
                pages.Add((boundaries[start], Slice(end)));
                start = end;
            }
            Duration = Math.Max(3000, startAt + PageTime * pages.Count);
            return;
        }
        Distance = overflow;
        origin = Math.Min(Distance, index == 0 ? offset : measure(text[..index]));
        MotionEnd = MotionStart + (long)Math.Ceiling((Distance - origin) * MillisecondsPerDip);
        Duration = Math.Max(3000, MotionEnd + Tail);
    }

    // Probe locally so a long message does not need repeated full-length
    // measurements for every narrow page. Positions are grapheme boundaries.
    private static int LastFit(int first, double width, Func<int, double> measure, int limit)
    {
        int low = first, high = first + 1;
        while (high < limit && measure(high) <= width)
        {
            low = high;
            high = first + 2 * (high - first);
        }
        high = Math.Min(high, limit);
        while (low + 1 < high)
        {
            int middle = (low + high) / 2;
            if (measure(middle) <= width) low = middle;
            else high = middle;
        }
        return low;
    }

    private int Page(long elapsed) => (int)Math.Clamp((elapsed - startAt) / PageTime, 0, pages.Count - 1);

    public NoticeFrame At(long elapsed)
    {
        if (pages.Count == 0) return new(text,
            Math.Clamp(origin + (elapsed - MotionStart) / MillisecondsPerDip, origin, Distance));
        int page = Page(elapsed);
        return new(pages[page].Text, 0, page + 1 < pages.Count ? startAt + (page + 1) * PageTime : null);
    }
}
