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
    public string DirectoryPath { get; } = Path.GetFullPath(folder);
    public Preferences Load()
    {
        var value = Read("settings", new Preferences());
        value.Normalize();
        return value;
    }

    public void Save(Preferences value) => Write("settings", value);
    internal List<string> ReadShelf(string id) => Read(id, new List<string>());
    internal void SaveShelf(string id, IReadOnlyList<string> list)
    {
        if (list.Count > 0) Write(id, list);
        else if (Directory.Exists(DirectoryPath)) File.Delete(Path.Combine(DirectoryPath, id + ".json"));
    }

    private T Read<T>(string name, T empty)
    {
        var path = Path.Combine(DirectoryPath, name + ".json");
        try
        {
            using var stream = File.OpenRead(path);
            if (stream.Length > MaxSize) throw new InvalidDataException("本地记录较大，请检查数据目录。");
            return JsonSerializer.Deserialize<T>(stream, Json) ?? throw new InvalidDataException("本地记录为空。");
        }
        catch (FileNotFoundException) { return empty; }
        catch (DirectoryNotFoundException) { return empty; }
        catch (JsonException ex) { throw new InvalidDataException($"读取 {name}.json 失败，原记录已保留。", ex); }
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
