using System.Text;

namespace NotchBase.Core;

public sealed class Shelves
{
    public const int MaxText = 65536;
    private readonly StateStore store;
    private readonly Preferences settings;
    private List<string> paths, texts;
    private List<string>? previous;
    private long undoUntil;
    public IReadOnlyList<string> Paths => paths;
    public IReadOnlyList<string> Texts => texts;
    public bool CanUndo => previous != null && Environment.TickCount64 < undoUntil;
    public long UndoMilliseconds => CanUndo ? Math.Max(0, undoUntil - Environment.TickCount64) : 0;
    public static StringComparer PathComparer => StringComparer.OrdinalIgnoreCase;

    public Shelves(Preferences settings, StateStore store)
    {
        this.store = store;
        this.settings = settings;
        paths = settings.RestoreFiles
            ? store.ReadShelf(Workspace.Files).Where(ValidPath).Distinct(PathComparer).ToList() : [];
        texts = settings.RestoreText
            ? store.ReadShelf(Workspace.Text).Where(ValidText).Distinct().Take(24).ToList() : [];
    }

    public static bool ValidPath(string? path) => !string.IsNullOrEmpty(path) &&
        !path.Contains('\0') && Path.IsPathFullyQualified(path) &&
        (!OperatingSystem.IsWindows() || (path.Length >= 3 && char.IsAsciiLetter(path[0]) && path[1] == ':' &&
          path[2] is '\\' or '/' && !path.AsSpan(2).Contains(':')));

    public static bool ValidText(string? text) => !string.IsNullOrWhiteSpace(text) &&
        !text.Contains('\0') && Encoding.UTF8.GetByteCount(text) <= MaxText;

    public void AddFiles(IEnumerable<string> incoming)
    {
        var files = incoming.ToList();
        if (files.Count == 0 || !files.All(ValidPath)) throw new InvalidDataException("请拖入本机的文件或文件夹。");
        var updated = files.Select(Path.GetFullPath).Concat(paths).Distinct(PathComparer).ToList();
        ReplaceFiles(updated);
    }

    public void RemoveFiles(IEnumerable<string> selection) => ReplaceFiles(paths.Except(selection, PathComparer).ToList());

    public void EndDrag(IEnumerable<string> selection, bool copied)
    {
        if (copied && settings.ConsumeFiles) RemoveFiles(selection);
    }

    private void ReplaceFiles(List<string> next)
    {
        if (settings.RestoreFiles) store.SaveShelf(Workspace.Files, next);
        paths = next;
    }

    public void PutText(string text, string? replacing = null)
    {
        if (!ValidText(text)) throw new InvalidDataException("请填写文字，每段最多 64 KiB。");
        if (replacing != null && !texts.Contains(replacing)) throw new InvalidDataException("原文字已移除，请重新保存。");
        var updated = texts.Where(t => t != replacing && t != text).ToList();
        updated.Insert(0, text);
        var undo = updated.Count <= texts.Count || updated.Count > settings.TextCapacity;
        ReplaceText(updated.Take(settings.TextCapacity).ToList(), undo);
    }

    public void RemoveText(string value) => ReplaceText(texts.Where(t => t != value).ToList(), true);
    public void ForgetUndo() => previous = null;
    public void Undo()
    {
        if (CanUndo) ReplaceText(previous!, false);
        else ForgetUndo();
    }

    private void ReplaceText(List<string> next, bool undoable)
    {
        if (settings.RestoreText) store.SaveShelf(Workspace.Text, next);
        previous = undoable ? texts : null;
        undoUntil = Environment.TickCount64 + 5000;
        texts = next;
    }

    public void Clear(string id)
    {
        if (id == Workspace.Text) ReplaceText([], false);
        if (id == Workspace.Files) ReplaceFiles([]);
    }

    public void SetRestoration(string id, bool enabled)
    {
        bool file = id == Workspace.Files;
        if (!file && id != Workspace.Text) throw new ArgumentOutOfRangeException(nameof(id));
        bool old = file ? settings.RestoreFiles : settings.RestoreText;
        if (old == enabled) return;
        var items = file ? paths : texts;
        // Remove the snapshot first when opting out, so a failed preferences write never leaves
        // a stale list that can resurface. Opting in snapshots the current in-memory contents.
        store.SaveShelf(id, enabled ? items : []);
        if (file) settings.RestoreFiles = enabled;
        else settings.RestoreText = enabled;
        try { store.Save(settings); }
        catch
        {
            if (file) settings.RestoreFiles = old;
            else settings.RestoreText = old;
            if (enabled) store.SaveShelf(id, []);
            throw;
        }
    }
}
