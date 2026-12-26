using System;
using System.Collections.Generic;
using System.Linq;
using NotchBase.SDK;

namespace NotchBase.Desktop;

internal enum NoticePause { Lock, DisplayOff, Menu, Gesture, Dialog, FullScreen, Sleep, Disconnect }

internal sealed class NoticeQueue(Func<long>? now = null, Func<DateTimeOffset>? localTime = null,
    Action? playSound = null)
{
    internal sealed record Item(Guid Id, string Source, CompactNotice Notice, NoticeKind Kind, DateTimeOffset PostedAt,
        bool IsSummary = false)
    {
        public int MinimumDuration => Kind == NoticeKind.Result ? 6000 : 3000;
    }
    // Only a result held for return needs its original content for ticket updates.
    internal sealed record Result(Guid Id, string Source, DateTimeOffset PostedAt, string Message, bool Unread,
        CompactNotice? Pending = null);

    private sealed class Ticket(Guid id, WeakReference<NoticeQueue> owner, int thread) : ICompactNoticeTicket
    {
        public Guid Id => id;
        public bool Cancel() => Environment.CurrentManagedThreadId == thread &&
            owner.TryGetTarget(out var queue) && queue.Cancel(id);
        public bool Update(NoticeSide side, string? value = null, double? progress = null)
            => Environment.CurrentManagedThreadId == thread && owner.TryGetTarget(out var queue) &&
               queue.Update(id, side, value, progress);
    }

    private readonly Func<long> clock = now ?? (() => Environment.TickCount64);
    private long? started;
    private long duration;
    private bool needsSurface = true;
    private bool announcedBurst;
    private (Guid Id, long Played, long Duration)? interrupted;
    private readonly HashSet<NoticePause> pauseReasons = new();
    private long played;
    private readonly LinkedList<Item> entries = new();
    private readonly Dictionary<Guid, LinkedListNode<Item>> index = new();
    private readonly List<Result> recent = [];
    public IReadOnlyList<Result> Recent => recent;
    public int UnreadCount => recent.Count(item => item.Unread);
    private WeakReference<NoticeQueue>? ticketOwner;
    public Item? Current => entries.First?.Value;
    public event Action? Changed;
    public event Action? RecentChanged;
    private void NotifyChange() => Changed?.Invoke();
    public bool IsPaused => pauseReasons.Count != 0;
    public bool IsAway => pauseReasons.Contains(NoticePause.Lock) || pauseReasons.Contains(NoticePause.DisplayOff);
    public long Elapsed => played + (started.HasValue ? Math.Max(0, clock() - started.Value) : 0);
    public long? Remaining => started.HasValue ? Math.Max(0, duration - Elapsed) : null;

    public void SetLocked(bool locked) => SetPaused(locked, NoticePause.Lock);

    public void DisplayChanged(int state)
    {
        // MONITOR_DISPLAY_STATE: 0 off, 1 on, 2 dim.
        if (state is 0 or 1 or 2) SetPaused(state == 0, NoticePause.DisplayOff);
    }

    public void SetPaused(bool paused, NoticePause reason)
    {
        if (paused == pauseReasons.Contains(reason)) return;
        bool wasAway = IsAway;
        bool wasPaused = IsPaused;
        if (paused) pauseReasons.Add(reason);
        else pauseReasons.Remove(reason);
        // A summary that never became readable can absorb a second absence.
        // Once seen, its results remain in the bell but must not be counted twice.
        if (!wasAway && IsAway && duration > 0 && Current is { IsSummary: true } shown)
        {
            Dequeue(shown.Id);
            return;
        }
        if (wasAway && !IsAway && Current?.IsSummary != true && recent.Exists(item => item.Pending != null))
        {
            ShowReturnSummary();
            return;
        }
        if (wasPaused == IsPaused || Current == null)
        {
            if (wasAway != IsAway) NotifyChange();
            return;
        }
        played = Elapsed;
        started = IsPaused || needsSurface ? null : clock();
        Changed?.Invoke();
    }

    private void ShowReturnSummary()
    {
        int count = recent.Count(item => item.Pending != null);
        if (count == 0)
        {
            if (Current is { IsSummary: true } empty) Dequeue(empty.Id);
            return;
        }
        var message = new CompactNotice(new(Text: $"{count} 条新提醒"));
        if (Current is { IsSummary: true } active)
        {
            if (active.Notice == message) return;
            entries.First!.Value = active with { Notice = message };
            NotifyChange();
            return;
        }
        // Give the summary the next readable turn. The interrupted entry
        // remains in the normal queue, where its owner may still revoke it.
        if (Current is { } current) interrupted = (current.Id, Elapsed, duration);
        var summary = new Item(Guid.NewGuid(), "", message,
            NoticeKind.Result, default, IsSummary: true);
        index.Add(summary.Id, entries.AddFirst(summary));
        Advance();
    }

    private void NotifyRecent()
    {
        if (Current?.IsSummary == true) ShowReturnSummary();
        RecentChanged?.Invoke();
    }

    public ICompactNoticeTicket? Post(CompactNotice notice, string source, NoticeKind? kind = null)
    {
        if (notice?.IsValid != true) return null;
        kind ??= notice.Left?.Progress != null || notice.Right?.Progress != null ? NoticeKind.Progress : NoticeKind.Result;
        if (!Enum.IsDefined(kind.Value)) return null;
        var id = Guid.NewGuid();
        var arrival = kind == NoticeKind.Result ? localTime?.Invoke() ?? DateTimeOffset.Now : default;
        Enqueue(new Item(id, source, notice, kind.Value, arrival));
        if (Current?.Id == id) Changed?.Invoke();
        return new Ticket(id, ticketOwner ??= new(this), Environment.CurrentManagedThreadId);
    }

    private void Enqueue(Item item)
    {
        bool away = IsAway;
        if (!away) index.Add(item.Id, entries.AddLast(item));
        if (item.Kind == NoticeKind.Result)
        {
            if (recent.Count == 50) recent.RemoveAt(recent.Count - 1);
            recent.Insert(0, new(item.Id, item.Source, item.PostedAt, item.Notice.AccessibilityLabel, true,
                away ? item.Notice : null));
            NotifyRecent();
        }
    }

    // A module may post during activation. Its tickets become live together
    // only after the candidate has passed the first view and storage checks.
    internal void CommitTo(NoticeQueue destination)
    {
        if (destination == this || entries.Count == 0) return;
        bool show = destination.Current == null;
        foreach (var item in entries) destination.Enqueue(item);
        ticketOwner?.SetTarget(destination);
        ticketOwner = null;
        Clear();
        if (show && destination.Current != null) destination.NotifyChange();
    }

    public void AwaitReadability()
    {
        if (needsSurface) return;
        needsSurface = true;
        if (started == null) return;
        played = Elapsed;
        started = null;
        Changed?.Invoke();
    }

    public void Readable(Guid id, long? duration = null)
    {
        if (Current is not { } item || item.Id != id || IsPaused) return;
        long requested = Math.Max(item.MinimumDuration, duration ?? this.duration);
        if (!needsSurface && requested == this.duration) return;
        needsSurface = false;
        started ??= clock();
        bool sound = item.Kind == NoticeKind.Result && (item.IsSummary ? this.duration == 0 : !announcedBurst);
        this.duration = requested;
        if (sound)
        {
            announcedBurst = true;
            playSound?.Invoke();
        }
        Changed?.Invoke();
    }

    private bool Update(Guid id, NoticeSide side, string? value, double? progress)
    {
        if (!index.TryGetValue(id, out var node))
        {
            if (!IsAway && Current?.IsSummary != true) return false;
            int position = recent.FindIndex(item => item.Id == id);
            if (position < 0 || recent[position].Pending?.Updating(side, value, progress) is not { } pending)
                return false;
            recent[position] = recent[position] with { Message = pending.AccessibilityLabel, Pending = pending };
            NotifyRecent();
            return true;
        }
        if (node.Value.Notice.Updating(side, value, progress) is not { } next) return false;
        if (node.Value.Notice != next)
        {
            node.Value = node.Value with { Notice = next };
            if (node.Value.Kind == NoticeKind.Result)
            {
                int position = recent.FindIndex(item => item.Id == id);
                if (position >= 0)
                {
                    recent[position] = recent[position] with { Message = next.AccessibilityLabel };
                    NotifyRecent();
                }
            }
            if (node == entries.First) NotifyChange();
        }
        return true;
    }

    public void Tick()
    {
        if (Remaining == 0 && Current is { } item) Dequeue(item.Id);
    }

    public bool Consume(Guid id)
    {
        if (Current is not { } item || item.Id != id) return false;
        if (!item.IsSummary && item.Kind == NoticeKind.Result) MarkRead(id);
        return Dequeue(id);
    }

    public bool OpenRecent(Guid id)
    {
        if (!recent.Exists(item => item.Id == id)) return false;
        MarkRead(id);
        Dequeue(id);
        return true;
    }

    public void MarkRead(Guid id)
    {
        int position = recent.FindIndex(item => item.Id == id && item.Unread);
        if (position < 0) return;
        recent[position] = recent[position] with { Unread = false, Pending = null };
        NotifyRecent();
    }

    public void MarkAllRead()
    {
        for (int i = 0; i < recent.Count; i++)
            if (recent[i].Unread) recent[i] = recent[i] with { Unread = false, Pending = null };
        NotifyRecent();
    }

    public void ClearRecent()
    {
        if (recent.Count == 0) return;
        recent.Clear();
        NotifyRecent();
    }

    private bool Cancel(Guid id)
    {
        if (!index.TryGetValue(id, out var entry))
        {
            if (recent.RemoveAll(item => item.Id == id && item.Pending != null) == 0) return false;
            NotifyRecent();
            return true;
        }
        if (entry.Value.Kind == NoticeKind.Result && recent.RemoveAll(item => item.Id == id) != 0)
            NotifyRecent();
        return Dequeue(id);
    }

    private bool Dequeue(Guid id)
    {
        if (!index.Remove(id, out var node)) return false;
        bool first = node == entries.First;
        entries.Remove(node);
        if (node.Value.IsSummary)
            for (int i = 0; i < recent.Count; i++)
                if (recent[i].Pending != null) recent[i] = recent[i] with { Pending = null };
        if (first) Advance();
        return true;
    }

    public void Remove(string source)
    {
        if (recent.RemoveAll(item => item.Source == source) != 0) NotifyRecent();
        bool first = Current?.Source == source;
        var node = entries.First;
        while (node != null)
        {
            var next = node.Next;
            if (node.Value.Source == source)
            {
                index.Remove(node.Value.Id);
                entries.Remove(node);
            }
            node = next;
        }
        if (first) Advance();
    }

    public void Clear()
    {
        ClearRecent();
        if (entries.Count == 0) return;
        entries.Clear();
        index.Clear();
        Advance();
    }

    private void Advance()
    {
        if (entries.Count == 0)
        {
            index.TrimExcess();
            announcedBurst = false;
        }
        started = null;
        duration = 0;
        needsSurface = true;
        played = 0;
        if (Current?.IsSummary != true && interrupted is { } saved)
        {
            if (saved.Id == Current?.Id) (played, duration) = (saved.Played, saved.Duration);
            interrupted = null;
        }
        Changed?.Invoke();
    }
}
