using System;
using System.Globalization;

namespace NotchBase.FocusTimer;

internal enum TimerStatus { Ready, Running, Paused, Finished }

/// Absolute monotonic deadlines preserve subsecond progress across pause, redraw and suspend.
internal sealed class Countdown(Func<long> now)
{
    public const int Maximum = 359999;
    public const int DefaultFocus = 1500, DefaultRest = 300;
    private int focusSeconds = DefaultFocus, restSeconds = DefaultRest;
    public static int ReadSeconds(string? value, int fallback) =>
        int.TryParse(value, NumberStyles.None, CultureInfo.InvariantCulture, out var seconds)
            ? Math.Clamp(seconds, 1, Maximum) : fallback;

    // Settings edits change the next round only. A manually chosen duration and an active
    // absolute deadline continue to belong to the round that the user started.
    public void Configure(Func<string, string?> read)
    {
        focusSeconds = ReadSeconds(read("FocusSeconds"), DefaultFocus);
        restSeconds = ReadSeconds(read("RestSeconds"), DefaultRest);
    }

    private readonly int?[] upcoming = new int?[2];
    private long deadline, paused;
    private int duration;
    private bool reported;
    public bool Rest { get; private set; }
    public string Phase => Rest ? "休息" : "专注";
    public TimerStatus Status { get; private set; }
    public bool Busy => Status is TimerStatus.Running or TimerStatus.Paused;
    public int Default => Rest ? restSeconds : focusSeconds;
    public int Total => Status == TimerStatus.Ready ? Seconds : duration;
    public long Milliseconds => Status switch
    {
        TimerStatus.Running => Math.Max(0, deadline - now()),
        TimerStatus.Paused => paused,
        TimerStatus.Ready => (upcoming[Rest ? 1 : 0] ?? Default) * 1000L,
        _ => 0
    };
    public int Seconds => (int)((Milliseconds + 999) / 1000);
    public static string Format(int seconds, bool alwaysHours = false)
    {
        var t = TimeSpan.FromSeconds(seconds);
        return alwaysHours || seconds >= 3600 ? $"{(int)t.TotalHours:00}:{t.Minutes:00}:{t.Seconds:00}" : $"{t.Minutes:00}:{t.Seconds:00}";
    }

    public void Select(bool rest)
    {
        if (Status == TimerStatus.Ready) Rest = rest;
    }

    public void SetSeconds(int seconds)
    {
        if (seconds is < 0 or > Maximum) return;
        if (Status == TimerStatus.Ready) upcoming[Rest ? 1 : 0] = seconds == Default ? null : seconds;
        else if (Status == TimerStatus.Paused && seconds > 0) Adjust(seconds - Seconds);
    }

    public void Adjust(int delta)
    {
        if (delta is < -Maximum or > Maximum || Status == TimerStatus.Finished) return;
        int seconds = Seconds;
        if (Status == TimerStatus.Ready) { SetSeconds(seconds + delta); return; }
        if (seconds == 0 || seconds + delta is < 1 or > Maximum) return;
        duration += delta;
        if (Status == TimerStatus.Paused) paused += delta * 1000L;
        else deadline += delta * 1000L;
    }

    public bool ApplyShortcut(TimerStatus expected, bool rest)
    {
        if (Status != expected || Rest != rest) return false;
        if (Status == TimerStatus.Running) Pause();
        else
        {
            if (Status == TimerStatus.Finished) Reset();
            Start();
        }
        return true;
    }

    public void Start()
    {
        if (Status is not (TimerStatus.Ready or TimerStatus.Paused) || Seconds == 0) return;
        if (Status == TimerStatus.Ready)
        {
            duration = Seconds;
            reported = false;
        }
        deadline = now() + Milliseconds;
        Status = TimerStatus.Running;
    }

    public void Pause()
    {
        if (Status != TimerStatus.Running) return;
        paused = Milliseconds;
        Status = paused == 0 ? TimerStatus.Finished : TimerStatus.Paused;
    }

    public bool Tick()
    {
        if (Status != TimerStatus.Running || Milliseconds > 0) return false;
        Status = TimerStatus.Finished;
        return true;
    }

    // Both Pause and Tick can cross the deadline. Report the round once
    // while leaving the finished result on the card for the user.
    public (string Phase, int Seconds)? TakeCompletion()
    {
        if (Status != TimerStatus.Finished || reported) return null;
        reported = true;
        return (Phase, duration);
    }

    public void Reset()
    {
        if (Status == TimerStatus.Running) return;
        var length = Status == TimerStatus.Ready ? Default : Math.Clamp(duration, 1, Maximum);
        Status = TimerStatus.Ready;
        SetSeconds(length);
    }

    public void NextPhase()
    {
        if (Status != TimerStatus.Finished) return;
        Status = TimerStatus.Ready;
        Rest = !Rest;
    }

    public void Cancel()
    {
        Status = TimerStatus.Ready;
        Rest = false;
        Array.Clear(upcoming);
    }
}
