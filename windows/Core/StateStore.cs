using System.Text;
using System.Text.Encodings.Web;
using System.Text.Json;

namespace NotchBase.Core;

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
    private readonly HashSet<string> unreadable = [];
    public IReadOnlyList<string> RecoveryNotices => notices;
    public string DirectoryPath { get; } = Path.GetFullPath(folder);

    public Preferences Load()
    {
        Preferences value;
        bool repaired = false;
        try { value = Read("settings", new Preferences()); }
        catch (JsonException) { value = new(); repaired = true; }
        repaired |= value.Normalize();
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
            File.Copy(Path.Combine(DirectoryPath, "settings.json"), backup, true);
            notices.Add($"已跳过损坏的设置。你可以在这里查看原始记录。\n{backup}");
        }
        return value;
    }

    public void Save(Preferences value) => Write("settings", value);
    internal List<string> ReadShelf(string id)
    {
        var title = id == Workspace.Text ? "文字暂存" : "文件中转";
        try
        {
            var rows = Read(id, new List<string>());
            unreadable.Remove(id);
            if (rows.RemoveAll(s => s == null) > 0)
                notices.Add($"已跳过「{title}」中的空记录，其他内容已恢复。");
            return rows;
        }
        catch (Exception e) when (e is JsonException or InvalidDataException or IOException or UnauthorizedAccessException)
        {
            // Never duplicate a private shelf. Leave the original in place until explicit opt-out.
            unreadable.Add(id);
            var path = Path.Combine(DirectoryPath, id + ".json");
            notices.Add($"「{title}」读取失败。原记录仍在以下位置。\n{path}\n请检查文件后重启。取回内容后，可在模块设置关闭再开启退出恢复，重新开始暂存。");
            return [];
        }
    }

    internal void SaveShelf(string id, IReadOnlyList<string> list)
    {
        if (unreadable.Contains(id))
            throw new InvalidDataException("原暂存记录读取失败。请先取回原记录，再到模块设置关闭并重新开启退出恢复。");
        if (list.Count > 0) Write(id, list);
        else DeleteShelf(id);
    }

    internal void DeleteShelf(string id)
    {
        try { File.Delete(Path.Combine(DirectoryPath, id + ".json")); }
        catch (DirectoryNotFoundException) { /* No stored list. */ }
        unreadable.Remove(id);
    }

    private T Read<T>(string name, T empty)
    {
        var path = Path.Combine(DirectoryPath, name + ".json");
        try
        {
            using var stream = File.OpenRead(path);
            if (stream.Length > MaxSize) throw new InvalidDataException("本地记录较大，请检查数据目录。");
            return JsonSerializer.Deserialize<T>(stream, Json) ?? throw new JsonException("本地记录为空。");
        }
        catch (FileNotFoundException) { return empty; }
        catch (DirectoryNotFoundException) { return empty; }
    }

    private void Write<T>(string name, T data)
    {
        var bytes = JsonSerializer.SerializeToUtf8Bytes(data, Json);
        if (bytes.Length > MaxSize) throw new InvalidDataException("记录过大，请减少列表内容后重试。");
        Directory.CreateDirectory(DirectoryPath);
        var target = Path.Combine(DirectoryPath, name + ".json");
        string temp = target + "." + Guid.NewGuid().ToString("N") + ".tmp";
        try
        {
            using (var stream = new FileStream(temp, FileMode.CreateNew, FileAccess.Write, FileShare.None))
            {
                stream.Write(bytes);
                stream.Flush();
            }
            File.Move(temp, target, true);
        }
        finally { if (File.Exists(temp)) File.Delete(temp); }
    }
}
