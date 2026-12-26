using System.Text;
using System.Text.Encodings.Web;
using System.Text.Json;
using System.Security.Cryptography;

namespace NotchBase.Core;

public sealed class ProfileConfirmationException(Exception cause)
    : IOException("无法确认保存结果。请重新打开 NotchBase，在「模块与页面」核对安装记录。", cause);

public sealed partial class StateStore(string folder, Func<string, FileStream> readProfile)
{
    public StateStore(string folder) : this(folder, File.OpenRead) { }
    private const int MaxSize = 8 * 1024 * 1024;
    private static readonly JsonSerializerOptions Json = new()
    {
        Encoder = JavaScriptEncoder.UnsafeRelaxedJsonEscaping,
        MaxDepth = 16
    };
    private readonly List<string> notices = [];
    private readonly object gate = new();
    public IReadOnlyList<string> RecoveryNotices => notices;
    public string DirectoryPath { get; } = Path.GetFullPath(folder);
    private string SettingsPath => Path.Combine(DirectoryPath, "settings.json");

    public Preferences Load()
    {
        Preferences value;
        string? revision = null;
        bool repaired = false;
        try
        {
            using var stream = readProfile(SettingsPath);
            revision = Revision(stream);
            stream.Position = 0;
            value = JsonSerializer.Deserialize<Preferences>(stream, Json) ?? throw new JsonException("本地记录为空。");
        }
        catch (FileNotFoundException) { value = new(); }
        catch (DirectoryNotFoundException) { value = new(); }
        catch (JsonException)
        {
            value = new();
            repaired = true;
        }
        value.Revision = revision;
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
                CheckRevision(revision);
                if (IsLink(backup)) throw new IOException("设置备份指向其他位置，请检查文件链接。");
                File.Copy(SettingsPath, backup, true);
            });
            notices.Add($"部分设置无法读取。原始记录已备份到以下位置。\n{backup}");
        }
        return value;
    }

    // Keep the revision check and replacement under the same short file lease
    // across all desktop sessions for this user.
    private FileStream OpenLease()
    {
        var guard = Path.Combine(DirectoryPath, "profile.lock");
        if (IsLink(DirectoryPath) || IsLink(guard) || IsLink(SettingsPath))
            throw new IOException("设置文件或数据文件夹指向其他位置，请检查文件链接。");
        try { return File.Open(guard, FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.None); }
        catch (IOException error)
        {
            throw new IOException("暂时无法保存设置。请检查文件占用和磁盘空间，稍后重试。", error);
        }
    }

    private void Update(Action changes)
    {
        lock (gate)
        {
            Directory.CreateDirectory(DirectoryPath);
            using var lease = OpenLease();
            changes();
        }
    }

    public void Save(Preferences value) => Update(() => SaveSettings(value));

    private void SaveSettings(Preferences value, bool confirm = false)
    {
        CheckRevision(value.Revision);
        var bytes = JsonSerializer.SerializeToUtf8Bytes(value, Json);
        if (bytes.Length > MaxSize) throw new InvalidDataException("记录过大，请减少列表内容后重试。");
        string temp = SettingsPath + "." + Guid.NewGuid().ToString("N") + ".tmp";
        try
        {
            using (var stream = new FileStream(temp, FileMode.CreateNew, FileAccess.Write, FileShare.None))
            {
                stream.Write(bytes);
                if (confirm) stream.Flush(flushToDisk: true);
            }
            File.Move(temp, SettingsPath, true);
            var revision = Convert.ToHexString(SHA256.HashData(bytes));
            if (confirm)
            {
                // Imports are infrequent. Read the committed name through the same path
                // a fresh process will use before reporting success or deleting a fallback.
                try { CheckRevision(revision); }
                catch (Exception e) when (e is IOException or UnauthorizedAccessException or InvalidDataException)
                {
                    throw new ProfileConfirmationException(e);
                }
            }
            value.Revision = revision;
        }
        finally { if (File.Exists(temp)) File.Delete(temp); }
    }

    private static bool IsLink(string path)
    {
        try { return (File.GetAttributes(path) & FileAttributes.ReparsePoint) != 0; }
        catch (FileNotFoundException) { return false; }
    }

    private void RecoverTransactions()
    {
        const string prefix = "settings.json.";
        bool cleaned = true;
        try
        {
            if (!Directory.Exists(DirectoryPath) || IsLink(DirectoryPath) ||
                !Directory.EnumerateFiles(DirectoryPath, prefix + "*.tmp").Any()) return;
            Update(() =>
            {
                foreach (string path in Directory.EnumerateFiles(DirectoryPath, prefix + "*.tmp"))
                {
                    var file = Path.GetFileName(path);
                    if (file.Length != prefix.Length + 36 || !file.StartsWith(prefix, StringComparison.Ordinal) ||
                        !file.EndsWith(".tmp", StringComparison.Ordinal) ||
                        !Guid.TryParseExact(file.AsSpan(prefix.Length, 32), "N", out _)) continue;
                    try
                    {
                        if (IsLink(path)) continue;
                        // Older releases can still hold a temporary file without the profile lock.
                        using var unused = File.OpenHandle(path, FileMode.Open, FileAccess.Read, FileShare.Delete);
                        File.Delete(path);
                    }
                    catch (FileNotFoundException) { /* The writer has already committed. */ }
                    catch (Exception e) when (e is IOException or UnauthorizedAccessException) { cleaned = false; }
                }
            });
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { cleaned = false; }
        if (!cleaned) notices.Add("临时文件仍在使用或需要访问权限。重新打开 NotchBase 后会再次尝试清理。");
    }

    private static string Revision(FileStream stream)
    {
        if (stream.Length > MaxSize) throw new InvalidDataException("本地记录较大，请检查数据目录。");
        return Convert.ToHexString(SHA256.HashData(stream));
    }

    // Keep the revision on each loaded model so two loads remain independent.
    private void CheckRevision(string? expected)
    {
        string? current = null;
        try
        {
            using var stream = readProfile(SettingsPath);
            current = Revision(stream);
        }
        catch (FileNotFoundException) { }
        if (current != expected)
            throw new IOException("另一窗口或会话已更改设置。请保留当前内容，重新打开 NotchBase 后再试。");
    }
}
