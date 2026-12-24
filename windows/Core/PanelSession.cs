using System.Drawing;

namespace NotchBase.Core;

public readonly record struct PointerSample(string Display, bool OnEdge, bool OnIsland,
    bool Busy = false, bool Click = false, bool FullScreen = false);

public sealed class EdgePolicy(Preferences settings)
{
    private long? entered;
    private string? display;
    private bool suppressed;
    public bool PassThrough => settings.Island && settings.ClickThrough;
    public bool ClickableEdge => (settings.EdgeWake & EdgeWake.Click) != 0;
    public bool DwellAtEdge => (settings.EdgeWake & EdgeWake.Dwell) != 0;
    public bool WholeIsland => settings.Island && !settings.ClickThrough && settings.Hover;
    public bool CanDwell(bool onEdge, bool onIsland) => DwellAtEdge && onEdge || WholeIsland && onIsland;
    public int Opacity(PointerSample pointer, bool edgeAvailable = true)
    {
        if (ClickableEdge && edgeAvailable && pointer.OnEdge && !pointer.Busy && !pointer.FullScreen) return 100;
        if (!pointer.OnIsland) return settings.IslandOpacity;
        if (settings.ClickThrough) return Math.Min(settings.PointerOpacity, settings.IslandOpacity);
        return WholeIsland ? settings.IslandOpacity : 100;
    }

    public static Rectangle TopEdge(Rectangle work, double scale)
    {
        int width = Math.Min(work.Width, (int)Math.Ceiling(120 * scale));
        return new(work.Left + (work.Width - width) / 2, work.Top, width, (int)Math.Ceiling(3 * scale));
    }

    public bool CanReveal(bool busy, bool fullScreen) => !PassThrough && !busy && !fullScreen;

    public void SuppressUntilExit()
    {
        suppressed = true;
        entered = null;
    }

    public void Reset()
    {
        entered = null;
        suppressed = false;
    }

    public bool Observe(PointerSample sample, long now)
    {
        // Changing screens restarts the dwell, but closing over another
        // screen's hot area must still require an explicit exit.
        if (sample.Display != display) entered = null;
        display = sample.Display;
        if (!CanDwell(sample.OnEdge, sample.OnIsland)) Reset();
        else if (sample.Busy || sample.Click || sample.FullScreen) SuppressUntilExit();
        else if (!suppressed) entered ??= now;
        return entered.HasValue && now - entered.Value >= settings.OpenDelay;
    }
}

/// The visual height is independent from the time allowed for pointer re-entry.
public sealed class PanelSession(Workspace workspace)
{
    private Preferences Settings => workspace.Settings;
    private long holdUntil;
    private long? leftAt;
    private (bool Pinned, int Page)? beforePreview;
    public int? PreviewPage { get; private set; }
    public int Page { get; private set; }
    public bool Expanded { get; private set; }
    public bool Pinned { get; private set; }
    private int Clamp(int page) => Math.Clamp(page, 0, Settings.Pages - 1);

    public void Open(int? page, long now, int hold = 350)
    {
        Page = Clamp(page ?? (Expanded ? Page : Settings.RememberPage ? Settings.LastPage : 0));
        Expanded = true;
        leftAt = null;
        holdUntil = now + hold;
    }

    public void TogglePin()
    {
        beforePreview = null;
        PreviewPage = null;
        Pinned = !Pinned;
        leftAt = null;
    }

    public void TogglePreview(int page)
    {
        if (PreviewPage == page) { EndPreview(); return; }
        beforePreview ??= (Pinned, Page);
        PreviewPage = Page = Clamp(page);
        Expanded = Pinned = true;
    }

    public void EndPreview()
    {
        if (beforePreview is not { } previous) return;
        beforePreview = null;
        PreviewPage = null;
        Expanded = Pinned = previous.Pinned;
        Page = Clamp(previous.Page);
        leftAt = null;
    }

    public void Collapse()
    {
        if (PreviewPage.HasValue) { EndPreview(); return; }
        Expanded = Pinned = false;
        leftAt = null;
    }

    public void Resize(int pages)
    {
        workspace.Resize(pages);
        Page = Clamp(Page);
        if (PreviewPage.HasValue) PreviewPage = Page;
    }

    public void Navigate(int delta, long now)
    {
        Page = (Page + delta % Settings.Pages + Settings.Pages) % Settings.Pages;
        if (PreviewPage.HasValue) PreviewPage = Page;
        else if (Settings.RememberPage) Settings.LastPage = Page;
        ProtectResize(now);
    }

    public void ProtectResize(long now)
    {
        holdUntil = Math.Max(holdUntil, now + 800);
        leftAt = null;
    }

    public bool ShouldClose(bool inside, bool interacting, long now)
    {
        if (!Expanded || inside || interacting || Pinned) { leftAt = null; return false; }
        leftAt ??= now;
        return now >= holdUntil && now - leftAt >= Settings.CloseDelay;
    }
}
