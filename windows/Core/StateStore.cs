using System.Text;
using System.Text.Encodings.Web;
using System.Text.Json;
using System.Security.Cryptography;

namespace NotchBase.Core;

// Each loaded model keeps its own revision, including when the same store loads twice.
// Revisions stay in memory so existing settings and shelf formats remain compatible.
internal sealed class StoredFile(string name)
{
    internal string Name { get; } = name;
    internal string? Revision { get; set; }
    internal bool Protected { get; set; }

    internal void EnsureWritable()
    {
        if (Protected)
            throw new InvalidDataException("暂存记录未能完整载入。请先取回原记录，再到模块设置关闭并重新开启退出恢复。");
    }
}

/// A profile and its two independent recovery lists live outside the installation folder.
public sealed class StateStore(string folder)
{
    private const int MaxSize = 8 * 1024 * 1024;
    private static readonly JsonSerializerOptions Json = new()
    {
        Encoder = JavaScriptEncoder.UnsafeRelaxedJsonEscaping,
        MaxDepth = 16
    };
    private readonly List<string> notices = [];
    private readonly object gate = new();
    private bool writing;
    public IReadOnlyList<string> RecoveryNotices => notices;
    public string DirectoryPath { get; } = Path.GetFullPath(folder);

    public Preferences Load()
    {
        Preferences value;
        var source = new StoredFile("settings");
        bool repaired = false;
        try { value = Read(source, new Preferences()); }
        catch (JsonException)
        {
            // A new profile opts in by default. A damaged one may have explicitly opted out.
            value = new() { RestoreFiles = false, RestoreText = false };
            repaired = true;
            notices.Add("文件中转和文字暂存已暂停退出恢复，原有列表保留。你可以在各自的模块设置中重新开启。");
        }
        value.Source = source;
        repaired |= value.Normalize();
        RecoverTransactions();
        int count = 0;
        foreach (var (id, card) in value.Cards.ToArray())
        {
            try
            {
                if (card != null && count < 24 && CardFile.Parse(Encoding.UTF8.GetBytes(card)).ModuleId == id)
                {
                    count++;
                    continue;
                }
            }
            catch (InvalidDataException) { /* Keep the other cards available. */ }
            repaired |= value.Cards.Remove(id);
        }
        repaired |= value.Order.RemoveAll(item => item.Id.StartsWith("shared.", StringComparison.Ordinal) &&
                                                !value.Cards.ContainsKey(item.Id)) > 0;
        if (repaired)
        {
            // Preserve the exact original before a later settings write can replace it.
            var backup = Path.Combine(DirectoryPath, "settings.recovered.json");
            Update(() =>
            {
                CheckRevision(source);
                File.Copy(Path.Combine(DirectoryPath, "settings.json"), backup, true);
            });
            notices.Add($"已跳过损坏的设置。你可以在这里查看原始记录。\n{backup}");
        }
        // Removed is the durable confirmation of a clear. A process exit can occur
        // between the settings commit and its cleanup callback.
        foreach (var item in value.Order.Where(p => p.Removed && p.Id is Workspace.Text or Workspace.Files))
        {
            if (!File.Exists(Path.Combine(DirectoryPath, item.Id + ".json"))) continue;
            try { FinishRemoval(value, item.Id); }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException)
            {
                var title = item.Id == Workspace.Text ? "文字暂存" : "文件中转";
                notices.Add($"已移除的「{title}」仍有本机记录。请检查数据目录权限，重新添加时会再次尝试清理。");
            }
        }
        return value;
    }

    internal void FinishRemoval(Preferences settings, string id)
    {
        if (id is not (Workspace.Text or Workspace.Files)) return;
        Update(() =>
        {
            CheckRevision(settings.Source);
            DeleteList(id);
        });
    }

    // Keep the revision check, replacement and any dependent cleanup in one short
    // transaction. The file lease also covers other desktop sessions of this user.
    internal void Update(Action changes)
    {
        lock (gate)
        {
            if (writing) { changes(); return; }
            Directory.CreateDirectory(DirectoryPath);
            var guard = Path.Combine(DirectoryPath, "profile.lock");
            if (IsLink(DirectoryPath) || IsLink(guard)) throw new IOException("请检查 NotchBase 本机数据目录的链接。");
            using var lease = File.Open(guard,
                FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.None);
            writing = true;
            try { changes(); }
            finally { writing = false; }
        }
    }

    public void Save(Preferences value) => Update(() =>
    {
        CheckRevision(value.Source);
        Write(value.Source, value);
    });

    internal List<string> ReadShelf(StoredFile source)
    {
        bool files = source.Name == Workspace.Files;
        var title = files ? "文件中转" : "文字暂存";
        var path = Path.Combine(DirectoryPath, source.Name + ".json");
        try
        {
            var rows = Read(source, new List<string>());
            int skipped = rows.RemoveAll(row => files ? !Shelves.ValidPath(row) : !Shelves.ValidText(row));
            var valid = rows.Distinct(files ? Shelves.PathComparer : StringComparer.Ordinal).ToList();
            if (!files && valid.Count > 24)
            {
                skipped += valid.Count - 24;
                valid.RemoveRange(24, valid.Count - 24);
            }
            source.Protected = skipped != 0;
            if (source.Protected)
                notices.Add($"「{title}」有 {skipped} 项未能载入，暂时只可查看。请先取回原记录，再到模块设置关闭并重新开启退出恢复。\n{path}");
            return valid;
        }
        catch (Exception e) when (e is JsonException or InvalidDataException or IOException or UnauthorizedAccessException)
        {
            // Never duplicate a private shelf. Leave the original in place until explicit opt-out.
            source.Protected = true;
            notices.Add($"「{title}」读取失败。原记录仍在以下位置。\n{path}\n请检查文件后重启。取回内容后，可在模块设置关闭再开启退出恢复，重新开始暂存。");
            return [];
        }
    }

    internal void SaveShelf(Preferences settings, StoredFile source, IReadOnlyList<string> list)
    {
        source.EnsureWritable();
        if (list.Count == 0) { DeleteShelf(settings, source); return; }
        Update(() =>
        {
            CheckRevision(settings.Source);
            CheckRevision(source);
            Write(source, list);
        });
    }

    internal void DeleteShelf(Preferences settings, StoredFile source) => Update(() =>
    {
        CheckRevision(settings.Source);
        CheckRevision(source);
        DeleteList(source.Name);
        source.Revision = null;
        source.Protected = false;
    });

    private static bool IsLink(string path)
    {
        try { return (File.GetAttributes(path) & FileAttributes.ReparsePoint) != 0; }
        catch (FileNotFoundException) { return false; }
    }

    private void DeleteList(string id)
    {
        var path = Path.Combine(DirectoryPath, id + ".json");
        if (IsLink(path)) throw new IOException($"请先移走指向其他位置的链接。\n{path}");
        // Cleanup failure must leave the last committed list in place for a retry.
        if (!DiscardTransactions(id))
            throw new IOException("暂存列表仍有临时文件正在使用或需要访问权限。请稍后重试。");
        File.Delete(path);
    }

    private void RecoverTransactions()
    {
        bool cleaned = true;
        try
        {
            if (!Directory.Exists(DirectoryPath) || IsLink(DirectoryPath) ||
                !Directory.EnumerateFiles(DirectoryPath, "*.tmp").Any()) return;
            Update(() =>
            {
                cleaned &= DiscardTransactions("settings");
                cleaned &= DiscardTransactions(Workspace.Text);
                cleaned &= DiscardTransactions(Workspace.Files);
            });
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException)
        { cleaned = false; }
        if (!cleaned) notices.Add("临时文件仍在使用或需要访问权限。重新打开 NotchBase 后会再次尝试清理。");
    }

    // Called only under the profile lock. A matching prefix alone never authorizes deletion.
    private bool DiscardTransactions(string name)
    {
        string prefix = name + ".json.";
        bool cleaned = true;
        foreach (string path in Directory.EnumerateFiles(DirectoryPath, prefix + "*.tmp"))
        {
            var file = Path.GetFileName(path);
            if (file.Length != prefix.Length + 36 || !file.StartsWith(prefix, StringComparison.Ordinal) ||
                !file.EndsWith(".tmp", StringComparison.Ordinal) ||
                !Guid.TryParseExact(file.AsSpan(prefix.Length, 32), "N", out _)) continue;
            try
            {
                if (IsLink(path)) continue;
                // Older releases can still hold a transfer file without the profile lock.
                using var unused = File.OpenHandle(path, FileMode.Open, FileAccess.Read, FileShare.Delete);
                File.Delete(path);
            }
            catch (FileNotFoundException) { /* The writer has already committed. */ }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException) { cleaned = false; }
        }
        return cleaned;
    }

    private static string Revision(FileStream stream)
    {
        // Never stream an unbounded file just to reject it. Oversize records can only
        // be cleared by an explicit user action.
        if (stream.Length > MaxSize)
            return $"large:{stream.Length}:{File.GetLastWriteTimeUtc(stream.SafeFileHandle).Ticks}";
        return Convert.ToHexString(SHA256.HashData(stream));
    }

    internal void CheckRevision(StoredFile source)
    {
        string? current = null;
        try
        {
            using var stream = File.OpenRead(Path.Combine(DirectoryPath, source.Name + ".json"));
            current = Revision(stream);
        }
        catch (FileNotFoundException) { }
        if (current != source.Revision)
            throw new IOException("本机记录已在其他窗口或会话中更改。请保留当前内容，重新打开 NotchBase 后再试。");
    }

    private T Read<T>(StoredFile source, T empty)
    {
        var path = Path.Combine(DirectoryPath, source.Name + ".json");
        source.Revision = null;
        try
        {
            using var stream = File.OpenRead(path);
            source.Revision = Revision(stream);
            if (stream.Length > MaxSize) throw new InvalidDataException("本地记录较大，请检查数据目录。");
            stream.Position = 0;
            return JsonSerializer.Deserialize<T>(stream, Json) ?? throw new JsonException("本地记录为空。");
        }
        catch (FileNotFoundException) { return empty; }
        catch (DirectoryNotFoundException) { return empty; }
    }

    private void Write<T>(StoredFile source, T data)
    {
        var bytes = JsonSerializer.SerializeToUtf8Bytes(data, Json);
        if (bytes.Length > MaxSize) throw new InvalidDataException("记录过大，请减少列表内容后重试。");
        var target = Path.Combine(DirectoryPath, source.Name + ".json");
        string temp = target + "." + Guid.NewGuid().ToString("N") + ".tmp";
        try
        {
            using (var stream = new FileStream(temp, FileMode.CreateNew, FileAccess.Write, FileShare.None))
            {
                stream.Write(bytes);
                stream.Flush();
            }
            File.Move(temp, target, true);
            source.Revision = Convert.ToHexString(SHA256.HashData(bytes));
        }
        finally { if (File.Exists(temp)) File.Delete(temp); }
    }
}
