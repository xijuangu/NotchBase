using System.Globalization;
using System.Text;
using System.Text.Encodings.Web;
using System.Text.Json;
using System.Text.Json.Serialization;

namespace NotchBase.Core;

public sealed record CardItem(string Kind, string Title, string Value);
public sealed record SharedCard(int Format, string Id, string Title, string Author, long Version,
                                IReadOnlyList<CardItem> Items)
{
    [JsonIgnore] public string ModuleId => "shared." + Id;
}

/// The format is shared with Swift. Only an explicit action on an installed item opens a link
/// or copies a string. Importing, restoring and previewing use the same data-only reader.
public static class CardFile
{
    public const int MaxBytes = 16 * 1024;
    private static readonly JsonSerializerOptions Json = new(JsonSerializerDefaults.General)
    {
        PropertyNamingPolicy = JsonNamingPolicy.CamelCase,
        Encoder = JavaScriptEncoder.UnsafeRelaxedJsonEscaping
    };
    private static readonly UTF8Encoding Strict = new(false, true);
    private const string BadFile = "请检查卡片格式，选择完整的 .notchmodule 文件。";

    public static bool IsCardPath(string path) => LocalPaths.ValidPath(path) &&
        string.Equals(Path.GetExtension(path), ".notchmodule", StringComparison.OrdinalIgnoreCase) &&
        !path.StartsWith(@"\\", StringComparison.Ordinal) && !path.StartsWith("//", StringComparison.Ordinal);

    public static SharedCard Read(string path)
    {
        if (!IsCardPath(path)) throw new InvalidDataException("请选择本机的 .notchmodule 文件。");

        path = Path.GetFullPath(path);
        if (OperatingSystem.IsWindows() && (path.AsSpan(2).Contains(':') ||
            new DriveInfo(Path.GetPathRoot(path)!).DriveType == DriveType.Network))
            throw new InvalidDataException("请先将卡片保存到本机。");
        var file = new FileInfo(path);
        for (FileSystemInfo? current = file; current != null;
             current = current is FileInfo f ? f.Directory : ((DirectoryInfo)current).Parent)
            if ((current.Attributes & FileAttributes.ReparsePoint) != 0)
                throw new InvalidDataException("请选择卡片原文件，避开快捷方式和链接。");
        if (file.Length > MaxBytes) throw new InvalidDataException("卡片大小上限为 16 KiB。");
        using var input = new FileStream(file.FullName, FileMode.Open, FileAccess.Read, FileShare.Read);
        var buffer = new byte[MaxBytes + 1];
        var read = input.ReadAtLeast(buffer, buffer.Length, throwOnEndOfStream: false);
        if (read != file.Length) throw new InvalidDataException("文件已变化，请重新选择。");
        return Parse(buffer.AsMemory(0, read));
    }

    public static byte[] Encode(SharedCard card)
    {
        var bytes = JsonSerializer.SerializeToUtf8Bytes(card, Json);
        _ = Parse(bytes);
        return bytes;
    }

    public static SharedCard Parse(ReadOnlyMemory<byte> bytes)
    {
        if (bytes.Length > MaxBytes) throw new InvalidDataException("卡片大小上限为 16 KiB。");
        if (bytes.Span.StartsWith(Encoding.UTF8.Preamble)) bytes = bytes[Encoding.UTF8.Preamble.Length..];
        try
        {
            using var doc = JsonDocument.Parse(bytes, new JsonDocumentOptions { MaxDepth = 5 });
            var root = doc.RootElement;
            Fields(root, "format", "id", "title", "author", "version", "items");
            if (root.GetProperty("format").GetInt32() != 1) throw new InvalidDataException("请选择格式版本 1 的卡片。");
            var id = root.GetProperty("id").GetString()!;
            var version = root.GetProperty("version").GetInt64();
            if (version < 1 || !ValidId(id)) throw new InvalidDataException("请检查卡片标识和版本号。");
            var items = root.GetProperty("items");
            if (items.GetArrayLength() is < 1 or > 6) throw new InvalidDataException("每张卡片可包含 1 至 6 行内容。");
            var rows = new List<CardItem>();
            foreach (var row in items.EnumerateArray())
            {
                Fields(row, "kind", "title", "value");
                var kind = row.GetProperty("kind").GetString()!;
                var value = row.GetProperty("value").GetString()!;
                bool valid = kind switch
                {
                    "clock" => Zone(value) != null,
                    "copy" => !string.IsNullOrWhiteSpace(value) && Encoding.UTF8.GetByteCount(value) <= 512 && Plain(value, true),
                    "link" => IsWebLink(value),
                    _ => false
                };
                if (!valid) throw new InvalidDataException(kind == "clock"
                    ? $"请检查第 {rows.Count + 1} 行的时区和大小写，例如 Asia/Shanghai。"
                    : $"请检查第 {rows.Count + 1} 行的类型和内容。");
                rows.Add(new(kind, Label(row, "title", 24), value));
            }
            return new(1, id, Label(root, "title", 32), Label(root, "author", 32), version, rows.AsReadOnly());
        }
        catch (Exception e) when (e is JsonException or InvalidOperationException or FormatException or ArgumentException)
        {
            throw new InvalidDataException(BadFile, e);
        }
    }

    internal static void Fields(JsonElement data, params string[] names)
    {
        var remaining = new HashSet<string>(names, StringComparer.Ordinal);
        foreach (var prop in data.EnumerateObject())
            if (!remaining.Remove(prop.Name) || prop.Value.ValueKind == JsonValueKind.Null)
                throw new InvalidDataException("请检查重复、多余或空白的字段。");
        if (remaining.Count != 0) throw new InvalidDataException(BadFile);
    }

    private static string Label(JsonElement obj, string key, int length)
    {
        string value = obj.GetProperty(key).GetString()!;
        if (string.IsNullOrWhiteSpace(value) || value != value.Trim() ||
            value.EnumerateRunes().Count() > length || !Plain(value))
            throw new InvalidDataException("请检查标题和署名的长度、首尾空格与隐藏字符。");
        return value;
    }

    internal static bool Plain(string text, bool multiline = false)
    {
        foreach (var rune in text.EnumerateRunes())
        {
            if (multiline && rune.Value is '\n' or '\t') continue;
            if (Rune.GetUnicodeCategory(rune) is UnicodeCategory.Control or UnicodeCategory.Format or
                UnicodeCategory.LineSeparator or UnicodeCategory.ParagraphSeparator or
                UnicodeCategory.PrivateUse or UnicodeCategory.OtherNotAssigned) return false;
            if (rune.Value is 0x034f or 0x115f or 0x1160 or 0x17b4 or 0x17b5 or
                >= 0x180b and <= 0x180f or 0x3164 or >= 0xfe00 and <= 0xfe0f or 0xffa0 or
                >= 0xe0000 and <= 0xe0fff) return false;
        }
        return true;
    }

    public static bool ValidId(string id) => id.Length <= 80 && id.Contains('.') &&
        id.Split('.').All(label => DomainLabel(label) && char.IsAsciiLetterLower(label[0]));

    private static bool DomainLabel(string part) =>
        part.Length is >= 1 and <= 63 && part[0] != '-' && part[^1] != '-' &&
        !part.StartsWith("xn--", StringComparison.Ordinal) &&
        part.All(c => char.IsAsciiLetterLower(c) || char.IsAsciiDigit(c) || c == '-');

    public static TimeZoneInfo? Zone(string value)
    {
        if (value is "UTC" or "GMT") return TimeZoneInfo.Utc;
        if (value.Length > 64 || !value.Contains('/') ||
            value.Split('/').Any(part => part.Length == 0 || !char.IsAsciiLetterUpper(part[0])) ||
            !value.Any(char.IsAsciiLetterLower) ||
            !value.All(c => char.IsAsciiLetterOrDigit(c) || "_+-/".Contains(c))) return null;
        // The lookup cache ignores case. Require the original spelling to map on a cold Windows process too.
        return TimeZoneInfo.TryConvertIanaIdToWindowsId(value, out _) &&
            TimeZoneInfo.TryFindSystemTimeZoneById(value, out var zone) ? zone : null;
    }

    public static bool IsWebLink(string text)
    {
        if (text.Length > 1024 || !text.StartsWith("https://", StringComparison.Ordinal) ||
            text.Any(c => c <= 32 || c >= 127 || "\"<>^".Contains(c)) ||
            !Uri.TryCreate(text, UriKind.Absolute, out var uri) || !uri.IsWellFormedOriginalString()) return false;
        var host = text[8..].Split('/', '?', '#')[0].ToLowerInvariant();
        var labels = host.Split('.');
        if (host.Length > 253 || labels.Length < 2 || !labels.All(DomainLabel) ||
            labels[0] is "localhost" or "localhost6" || labels[^1].Length < 2 || !labels[^1].All(char.IsAsciiLetter) ||
            labels[^1] is "local" or "localhost" or "localdomain" or "internal" or "home" or "lan" or "corp" or "arpa" or "invalid" or "test")
            return false;
        Span<byte> decoded = stackalloc byte[text.Length];
        int used = 0;
        for (int i = 0; i < text.Length; ++i)
        {
            if (text[i] != '%') decoded[used++] = (byte)text[i];
            else
            {
                if (i + 2 >= text.Length || !byte.TryParse(text.AsSpan(i + 1, 2), NumberStyles.AllowHexSpecifier,
                    CultureInfo.InvariantCulture, out var octet)) return false;
                decoded[used++] = octet;
                i += 2;
            }
        }
        try
        {
            string value = Strict.GetString(decoded[..used]);
            return Plain(value) && !value.Contains('\\');
        }
        catch (DecoderFallbackException) { return false; }
    }
}
