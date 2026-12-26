using System;
using System.Collections.Generic;
using System.Linq;
using NotchBase.SDK;

namespace NotchBase.Desktop;

internal sealed class NoticeQueue(Func<long>? now = null, Func<DateTimeOffset>? localTime = null,
    Action? playSound = null)
{
    internal sealed record Item(Guid Id, string Source, CompactNotice Notice, NoticeKind Kind, DateTimeOffset PostedAt)
    {
        public int MinimumDuration => Kind == NoticeKind.Result ? 6000 : 3000;
    }
    internal sealed record Result(Guid Id, string Source, DateTimeOffset PostedAt, string Message, bool Unread);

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
    private readonly HashSet<string> pauseReasons = new();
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
    public long Elapsed => played + (started.HasValue ? Math.Max(0, clock() - started.Value) : 0);
    public long? Remaining => started.HasValue ? Math.Max(0, duration - Elapsed) : null;

    public void SetPaused(bool paused, string reason)
    {
        bool wasPaused = IsPaused;
        if (paused) pauseReasons.Add(reason);
        else pauseReasons.Remove(reason);
        if (wasPaused == IsPaused || Current == null) return;
        played = Elapsed;
        started = IsPaused || needsSurface ? null : clock();
        Changed?.Invoke();
    }

    public ICompactNoticeTicket? Post(CompactNotice notice, string source, NoticeKind? kind = null)
    {
        if (notice?.IsValid != true) return null;
        kind ??= notice.Left?.Progress != null || notice.Right?.Progress != null ? NoticeKind.Progress : NoticeKind.Result;
        if (!Enum.IsDefined(kind.Value)) return null;
        var id = Guid.NewGuid();
        var arrival = kind == NoticeKind.Result ? localTime?.Invoke() ?? DateTimeOffset.Now : default;
        Enqueue(new Item(id, source, notice, kind.Value, arrival));
        if (entries.Count == 1) Changed?.Invoke();
        return new Ticket(id, ticketOwner ??= new(this), Environment.CurrentManagedThreadId);
    }

    private void Enqueue(Item item)
    {
        index.Add(item.Id, entries.AddLast(item));
        if (item.Kind == NoticeKind.Result)
        {
            if (recent.Count == 50) recent.RemoveAt(recent.Count - 1);
            recent.Insert(0, new(item.Id, item.Source, item.PostedAt, item.Notice.AccessibilityLabel, true));
            RecentChanged?.Invoke();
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
        if (show) destination.NotifyChange();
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
        this.duration = requested;
        if (item.Kind == NoticeKind.Result && !announcedBurst)
        {
            announcedBurst = true;
            playSound?.Invoke();
        }
        Changed?.Invoke();
    }

    private bool Update(Guid id, NoticeSide side, string? value, double? progress)
    {
        if (!index.TryGetValue(id, out var node) ||
            node.Value.Notice.Updating(side, value, progress) is not { } next) return false;
        if (node.Value.Notice != next)
        {
            node.Value = node.Value with { Notice = next };
            if (node.Value.Kind == NoticeKind.Result)
            {
                int position = recent.FindIndex(item => item.Id == id);
                if (position >= 0)
                {
                    recent[position] = recent[position] with { Message = next.AccessibilityLabel };
                    RecentChanged?.Invoke();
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
        if (item.Kind == NoticeKind.Result) MarkRead(id);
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
        recent[position] = recent[position] with { Unread = false };
        RecentChanged?.Invoke();
    }

    public void MarkAllRead()
    {
        for (int i = 0; i < recent.Count; i++)
            if (recent[i].Unread) recent[i] = recent[i] with { Unread = false };
        RecentChanged?.Invoke();
    }

    public void ClearRecent()
    {
        if (recent.Count == 0) return;
        recent.Clear();
        RecentChanged?.Invoke();
    }

    private bool Cancel(Guid id)
    {
        if (!index.TryGetValue(id, out var entry)) return false;
        if (entry.Value.Kind == NoticeKind.Result && recent.RemoveAll(item => item.Id == id) != 0)
            RecentChanged?.Invoke();
        return Dequeue(id);
    }

    private bool Dequeue(Guid id)
    {
        if (!index.Remove(id, out var node)) return false;
        bool first = node == entries.First;
        entries.Remove(node);
        if (first) Advance();
        return true;
    }

    public void Remove(string source)
    {
        if (recent.RemoveAll(item => item.Source == source) != 0) RecentChanged?.Invoke();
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
        Changed?.Invoke();
    }
}
