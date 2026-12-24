using System;
using System.Collections.Generic;
using NotchBase.SDK;

namespace NotchBase.Desktop;

internal sealed class NoticeQueue(Func<long>? now = null)
{
    internal sealed record Item(Guid Id, string Source, CompactNotice Notice);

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
    private readonly HashSet<string> pauseReasons = new();
    private long played;
    private readonly LinkedList<Item> entries = new();
    private readonly Dictionary<Guid, LinkedListNode<Item>> index = new();
    private WeakReference<NoticeQueue>? ticketOwner;
    public Item? Current => entries.First?.Value;
    public event Action? Changed;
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

    public ICompactNoticeTicket? Post(CompactNotice notice, string source)
    {
        if (notice?.IsValid != true) return null;
        var id = Guid.NewGuid();
        index.Add(id, entries.AddLast(new Item(id, source, notice)));
        if (entries.Count == 1) Changed?.Invoke();
        return new Ticket(id, ticketOwner ??= new(this), Environment.CurrentManagedThreadId);
    }

    // A module may post during activation. Its tickets become live together
    // only after the candidate has passed the first view and storage checks.
    internal void CommitTo(NoticeQueue destination)
    {
        if (destination == this || entries.Count == 0) return;
        bool show = destination.Current == null;
        foreach (var item in entries)
            destination.index.Add(item.Id, destination.entries.AddLast(item));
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
        long requested = Math.Max(3000, duration ?? this.duration);
        if (Current?.Id != id || IsPaused || (!needsSurface && requested == this.duration)) return;
        needsSurface = false;
        started ??= clock();
        this.duration = requested;
        Changed?.Invoke();
    }

    private bool Update(Guid id, NoticeSide side, string? value, double? progress)
    {
        if (!index.TryGetValue(id, out var node) ||
            node.Value.Notice.Updating(side, value, progress) is not { } next) return false;
        if (node.Value.Notice != next)
        {
            node.Value = node.Value with { Notice = next };
            if (node == entries.First) NotifyChange();
        }
        return true;
    }

    public void Tick()
    {
        if (Remaining == 0 && Current is { } item) Consume(item.Id);
    }

    public bool Consume(Guid id) => Current?.Id == id && Cancel(id);

    private bool Cancel(Guid id)
    {
        if (!index.Remove(id, out var node)) return false;
        bool first = node == entries.First;
        entries.Remove(node);
        if (first) Advance();
        return true;
    }

    public void Remove(string source)
    {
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
        if (entries.Count == 0) return;
        entries.Clear();
        index.Clear();
        Advance();
    }

    private void Advance()
    {
        if (entries.Count == 0) index.TrimExcess();
        started = null;
        duration = 0;
        needsSurface = true;
        played = 0;
        Changed?.Invoke();
    }
}
