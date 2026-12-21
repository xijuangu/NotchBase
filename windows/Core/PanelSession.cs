namespace NotchBase.Core;

public enum EdgeAction { None, ArmDrop, Open }
public readonly record struct EdgeInput(bool Hot, bool Holding, bool MovingWindow, bool OtherButton,
    bool FullScreen, bool Hover, bool Dwelled, bool Suppressed, bool Captured = false);

public static class EdgePolicy
{
    public static EdgeAction Decide(EdgeInput state)
    {
        if (!state.Hot || !state.Hover || state.Captured || state.OtherButton || state.MovingWindow ||
            state.FullScreen || state.Suppressed) return EdgeAction.None;
        if (state.Holding) return EdgeAction.ArmDrop;
        return state.Dwelled ? EdgeAction.Open : EdgeAction.None;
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

    public string? Target(bool files, bool text)
    {
        var id = files ? Workspace.Files : text ? Workspace.Text : null;
        return id != null && workspace.Active(id) ? id : null;
    }
}
