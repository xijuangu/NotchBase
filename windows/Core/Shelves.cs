using System.Text;

namespace NotchBase.Core;

public sealed class Shelves
{
    public const int MaxText = 65536;
    private static readonly UTF8Encoding StrictUtf8 = new(false, true);
    private readonly StateStore store;
    private readonly Preferences settings;
    private readonly StoredFile fileList = new(Workspace.Files);
    private readonly StoredFile textList = new(Workspace.Text);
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
        bool Removed(string id) => settings.Order.Any(p => p.Id == id && p.Removed);
        paths = settings.RestoreFiles && !Removed(Workspace.Files) ? store.ReadShelf(fileList) : [];
        texts = settings.RestoreText && !Removed(Workspace.Text) ? store.ReadShelf(textList) : [];
    }

    // Reject malformed UTF-16 before either JSON or file APIs can replace it with U+FFFD.
    private static bool ValidUnicode(string value, int limit)
    {
        if (value.Length > limit || value.Contains('\0')) return false;
        try { return StrictUtf8.GetByteCount(value) <= limit; }
        catch (EncoderFallbackException) { return false; }
    }

    public static bool ValidPath(string? path) => !string.IsNullOrEmpty(path) &&
        ValidUnicode(path, int.MaxValue) && Path.IsPathFullyQualified(path) &&
        (!OperatingSystem.IsWindows() || (path.Length >= 3 && char.IsAsciiLetter(path[0]) && path[1] == ':' &&
          path[2] is '\\' or '/' && !path.AsSpan(2).Contains(':')));

    public static bool ValidText(string? text) => !string.IsNullOrWhiteSpace(text) &&
        ValidUnicode(text, MaxText);

    // 2.0.0 could store a 260-unit prefix. Existence alone cannot distinguish it
    // from the intended item. Only a fresh selection can confirm such a name.
    private readonly HashSet<string> selected = new(PathComparer);
    public bool NeedsReselection(string path) =>
        !settings.FullFilePaths && path.Length == 260 && !selected.Contains(path);

    public void MoveFileFirst(string path)
    {
        if (paths.Contains(path, PathComparer))
            ReplaceFiles(paths.Prepend(path).Distinct(PathComparer).ToList());
    }

    public void AddFiles(IEnumerable<string> incoming)
    {
        var files = incoming.ToList();
        if (files.Count == 0 || !files.All(ValidPath)) throw new InvalidDataException("请拖入本机的文件或文件夹。");
        var added = files.Select(Path.GetFullPath).ToArray();
        var updated = added.Concat(paths).Distinct(PathComparer).ToList();
        if (settings.FullFilePaths || !added.Any(p => p.Length == 260))
        {
            ReplaceFiles(updated);
            return;
        }

        var confirmed = added.Where(p => p.Length == 260).ToHashSet(PathComparer);
        if (settings.RestoreFiles && paths.All(p => !NeedsReselection(p) || confirmed.Contains(p)))
        {
            store.Update(() =>
            {
                // Both the existing list and the new snapshot are now unambiguous.
                fileList.EnsureWritable();
                store.CheckRevision(fileList);
                settings.FullFilePaths = true;
                bool saved = false;
                try
                {
                    store.Save(settings);
                    saved = true;
                    ReplaceFiles(updated);
                }
                catch
                {
                    settings.FullFilePaths = false;
                    if (saved) store.Save(settings);
                    throw;
                }
            });
            selected.Clear();
        }
        else
        {
            ReplaceFiles(updated);
            selected.UnionWith(confirmed);
        }
    }

    public void RemoveFiles(IEnumerable<string> selection) => ReplaceFiles(paths.Except(selection, PathComparer).ToList());

    public void EndDrag(IEnumerable<string> selection, bool copied)
    {
        if (copied && settings.ConsumeFiles) RemoveFiles(selection);
    }

    private void ReplaceFiles(List<string> next)
    {
        if (settings.RestoreFiles) store.SaveShelf(settings, fileList, next);
        paths = next;
        if (selected.Count > 0) selected.IntersectWith(next);
    }

    public void PutText(string text, string? replacing = null)
    {
        if (!ValidText(text)) throw new InvalidDataException("请填写文字，每段最多 64 KiB。");
        if (replacing != null && !texts.Contains(replacing)) throw new InvalidDataException("原文字已移除，请重新保存。");
        var updated = texts.Where(t => t != replacing && t != text).ToList();
        updated.Insert(0, text);
        // A lower capacity applies on the next addition. Editing or reordering keeps older entries.
        bool added = updated.Count > texts.Count;
        bool trim = added && updated.Count > settings.TextCapacity;
        ReplaceText(trim ? updated.Take(settings.TextCapacity).ToList() : updated, !added || trim);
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
        if (settings.RestoreText) store.SaveShelf(settings, textList, next);
        previous = undoable ? texts : null;
        undoUntil = Environment.TickCount64 + 5000;
        texts = next;
    }

    public void Clear(string id)
    {
        if (id is not (Workspace.Text or Workspace.Files)) return;
        // When recovery is paused the user only sees session entries. A confirmed
        // module removal explicitly includes the stored list as well.
        if (id == Workspace.Text ? settings.RestoreText : settings.RestoreFiles)
            store.DeleteShelf(settings, id == Workspace.Text ? textList : fileList);
        else if (settings.Order.Any(p => p.Id == id && p.Removed))
            store.FinishRemoval(settings, id);
        if (id == Workspace.Text) { texts = []; ForgetUndo(); }
        else { paths = []; selected.Clear(); }
    }

    public void SetRestoration(string id, bool enabled) => store.Update(() => ChangeRestoration(id, enabled));

    private void ChangeRestoration(string id, bool enabled)
    {
        bool file = id == Workspace.Files;
        if (!file && id != Workspace.Text) throw new ArgumentOutOfRangeException(nameof(id));
        bool old = file ? settings.RestoreFiles : settings.RestoreText;
        if (old == enabled) return;
        bool wasConfirmed = settings.FullFilePaths;
        var source = file ? fileList : textList;
        var next = file ? paths : texts;
        if (enabled)
        {
            // A settings recovery can leave a private list in place. Only read it after
            // explicit opt-in. Merging may exceed the cap, but cannot silently trim it.
            var preserved = store.ReadShelf(source);
            if (source.Protected)
                throw new InvalidDataException($"暂存记录未能完整载入。请先取回并移走原文件，再开启退出恢复。\n{Path.Combine(store.DirectoryPath, id + ".json")}");
            if (preserved.Count > 0)
            {
                next = next.Concat(preserved).Distinct(file ? PathComparer : StringComparer.Ordinal).ToList();
                if (!file && next.Count > 24)
                    throw new InvalidDataException("原有文字和当前内容合计超过 24 段，请先整理当前列表再开启退出恢复。");
            }
        }
        else store.CheckRevision(source);
        // A session-only selection may be saved for the first time here. A retained
        // legacy path still requires a fresh selection before the whole list is trusted.
        bool confirmed = file && enabled && selected.Count > 0 && !next.Any(NeedsReselection);
        void Select(bool value)
        {
            if (file)
            {
                settings.RestoreFiles = value;
                settings.FullFilePaths = wasConfirmed || (value && confirmed);
            }
            else settings.RestoreText = value;
        }

        // Persist the user's choice first. If writing or deleting the list fails the
        // original snapshot is still present, and we can restore the old choice.
        Select(enabled);
        try { store.Save(settings); }
        catch { Select(old); throw; }
        try
        {
            if (enabled) store.SaveShelf(settings, source, next);
            else store.DeleteShelf(settings, source);
        }
        catch
        {
            Select(old);
            try { store.Save(settings); }
            catch (Exception ex)
            {
                Select(enabled);
                throw new InvalidDataException("退出恢复设置已保存，暂存列表更新失败。请检查数据目录权限。", ex);
            }
            throw;
        }
        if (file)
        {
            paths = next;
            if (confirmed) selected.Clear();
        }
        else if (next != texts) { texts = next; ForgetUndo(); }
    }
}
