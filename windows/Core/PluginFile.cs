using System.Globalization;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.Json.Serialization;

namespace NotchBase.Core;

[Flags]
public enum PluginCapabilities { None = 0, Actions = 1, FileDrop = 2, TextDrop = 4, CompactNotices = 8, ModuleLayout = 16 }

public sealed record PluginIdentity(string Id, string Title, string Author, string Version,
    string Summary, string Sha256, string PackageHash)
{
    [JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)]
    public string? MinimumHostVersion { get; init; }

    [JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingDefault)]
    public PluginCapabilities Capabilities { get; init; }
}

/// A preview owns the complete bytes. Installation never reopens a sender's path.
public sealed class PluginFile
{
    public const string Platform = "windows-x64";
    // The extracted Module Kit builds this reader without the repository's VERSION file.
    public const string CurrentHostVersion = "2.10.1";
    private const PluginCapabilities AddedIn260 = PluginCapabilities.CompactNotices | PluginCapabilities.ModuleLayout;
    private static readonly Version FirstVersionWithCapabilities = new(2, 5, 0);
    public const int MaxBytes = 12 * 1024 * 1024;
    public const int MaxPayload = 8 * 1024 * 1024;
    private const string Invalid = "无法读取模块包，请重新下载或联系作者。";
    private readonly byte[] snapshot;
    private readonly byte[] payload;
    public PluginIdentity Info { get; }
    public string Icon { get; }

    private PluginFile(PluginIdentity info, byte[] bytes, byte[] dll, string icon)
    {
        Info = info;
        Icon = icon;
        snapshot = bytes;
        payload = dll;
    }

    // Segoe Fluent Icons uses the BMP private-use range. Also accept one visible
    // Unicode symbol (including surrogate pairs), never a label or control code.
    public static string DisplayIcon(string? icon) =>
        icon is { Length: 1 or 2 } && Rune.TryGetRuneAt(icon, 0, out var symbol) &&
        symbol.Utf16SequenceLength == icon.Length && (symbol.Value is >= 0xE000 and <= 0xF8FF ||
        Rune.IsSymbol(symbol) && symbol != Rune.ReplacementChar) ? icon : "\uE74C";

    // Both the installed module and the independent preview fall back to the launcher.
    public static string? CompactLabel(string? text) =>
        text is { Length: <= 24 } && !string.IsNullOrWhiteSpace(text) && CardFile.Plain(text) &&
        !text.EnumerateRunes().Contains(Rune.ReplacementChar) ? text.Trim() : null;

    internal void CopyTo(Stream target) => target.Write(snapshot);
    public Stream OpenPayload() => new MemoryStream(payload, writable: false);
    public static bool IsPluginPath(string path) => LocalPaths.ValidPath(path) &&
        string.Equals(Path.GetExtension(path), ".notchplugin", StringComparison.OrdinalIgnoreCase) &&
        !path.StartsWith("//", StringComparison.Ordinal);

    internal static bool ValidName(string? name) => name is { Length: >= 1 and <= 255 } &&
        !name.Contains('/') && !name.Contains('\\') && CardFile.Plain(name);

    public static PluginFile Read(string path, string? expectedHash = null)
    {
        if (!IsPluginPath(path)) throw new InvalidDataException("请选择本机的 .notchplugin 文件。");
        var file = new FileInfo(path);
        if (!ValidName(file.Name)) throw new InvalidDataException("请检查模块包的文件名，移除隐藏字符后重试。");
        if (OperatingSystem.IsWindows() && new DriveInfo(Path.GetPathRoot(file.FullName)!).DriveType == DriveType.Network)
            throw new InvalidDataException("请先把模块包保存到本机。");
        for (FileSystemInfo? item = file; item != null; item = item is FileInfo f ? f.Directory : ((DirectoryInfo)item).Parent)
            if ((item.Attributes & FileAttributes.ReparsePoint) != 0)
                throw new InvalidDataException("请选择模块包原文件，避开快捷方式和链接。");
        using var input = new FileStream(file.FullName, FileMode.Open, FileAccess.Read, FileShare.Read);
        if (input.Length is <= 0 or > MaxBytes) throw new InvalidDataException("模块包大小上限为 12 MiB。");
        var bytes = new byte[(int)input.Length];
        input.ReadExactly(bytes);
        if (input.ReadByte() != -1) throw new InvalidDataException("文件已更改，请重新选择。");
        return ParseOwned(bytes, expectedHash);
    }

    public static PluginFile Parse(ReadOnlySpan<byte> bytes) => bytes.Length is > 0 and <= MaxBytes
        ? ParseOwned(bytes.ToArray(), null) : throw new InvalidDataException(Invalid);

    private static PluginFile ParseOwned(byte[] bytes, string? expectedHash)
    {
        string hash = Digest(bytes);
        if (expectedHash != null && hash != expectedHash) throw new InvalidDataException("本机副本已变化，请重新导入可信的原文件。");
        try
        {
            using var doc = JsonDocument.Parse(bytes, new JsonDocumentOptions { MaxDepth = 2 });
            var root = doc.RootElement;
            string[] fields = ["format", "platform", "id", "title", "author", "version", "summary", "sha256", "payload"];
            string? minimum = null;
            var capabilities = PluginCapabilities.None;
            switch (root.TryGetProperty("format", out var format) ? format.GetRawText() : null)
            {
                case "1":
                    CardFile.Fields(root, fields);
                    break;
                case "2":
                    if (!root.TryGetProperty("minimumHostVersion", out var host) || host.ValueKind != JsonValueKind.String)
                        throw new InvalidDataException("minimumHostVersion 应为版本号字符串，例如 \"2.5.0\"。");
                    minimum = host.GetString();
                    root.TryGetProperty("capabilities", out var list);
                    capabilities = ReadCapabilities(list);
                    CardFile.Fields(root, [.. fields, "minimumHostVersion", "capabilities"]);
                    break;
                default:
                    throw new InvalidDataException("请使用格式版本 1 或 2 的模块包。");
            }
            string Field(string key) => root.GetProperty(key).GetString() ?? throw new InvalidDataException(Invalid);
            if (Field("platform") != Platform)
                throw new InvalidDataException(Field("platform") == "macos-arm64"
                    ? "此模块适用于 Mac。请向作者获取 Windows x64 版。" : "请选择适用于 Windows x64 的模块包。");
            if (minimum != null)
            {
                if (!ValidMinimum(minimum))
                    throw new InvalidDataException("minimumHostVersion 请填写 2.5.0 或更高版本，使用三段数字，省略前导零。");
                if (!ValidRequirements(minimum, capabilities))
                    throw new InvalidDataException("紧凑通知和自适应布局需要 minimumHostVersion 为 2.6.0 或更高版本。");
                if (Version.Parse(minimum) > Version.Parse(CurrentHostVersion))
                    throw new InvalidDataException($"此模块需要 NotchBase {minimum} 或更高版本，当前为 {CurrentHostVersion}。请先更新 NotchBase。");
            }
            var info = new PluginIdentity(Field("id"), Field("title"), Field("author"), Field("version"),
                Field("summary"), Field("sha256"), hash) { MinimumHostVersion = minimum, Capabilities = capabilities };
            if (!Valid(info)) throw new InvalidDataException("请检查模块标识、版本、标题、署名和摘要。");
            var encoded = Field("payload");
            if (encoded.Length == 0 || encoded.Length > (MaxPayload + 2) / 3 * 4 || encoded.Any(char.IsWhiteSpace))
                throw new InvalidDataException("请选择包含一份 DLL 的模块包，DLL 最大为 8 MiB。");
            byte[] dll = Convert.FromBase64String(encoded);
            if (dll.Length > MaxPayload || info.Sha256 != Digest(dll) || Convert.ToBase64String(dll) != encoded)
                throw new InvalidDataException("模块内容校验失败。请重新下载完整文件。");
            var module = PluginMetadata.Read(dll);
            CheckActivityVersion(module, minimum);
            if (module.Id != info.Id || module.Title != info.Title)
                throw new InvalidDataException("模块的名称或标识与程序中的声明不同，请联系作者。");
            return new(info, bytes, dll, module.Icon);
        }
        catch (Exception e) when (e is JsonException or InvalidOperationException or FormatException or ArgumentException)
        {
            throw new InvalidDataException(Invalid, e);
        }
    }

    private static readonly (PluginCapabilities Flag, string Name)[] Capabilities =
    [
        (PluginCapabilities.Actions, "actions"),
        (PluginCapabilities.FileDrop, "fileDrop"),
        (PluginCapabilities.TextDrop, "textDrop"),
        (PluginCapabilities.CompactNotices, "compactNotices"),
        (PluginCapabilities.ModuleLayout, "moduleLayout")
    ];

    public static string[] CapabilityNames(PluginCapabilities flags) =>
        Capabilities.Where(c => (flags & c.Flag) != 0).Select(c => c.Name).ToArray();

    private static PluginCapabilities ReadCapabilities(JsonElement list)
    {
        if (list.ValueKind != JsonValueKind.Array || list.GetArrayLength() > Capabilities.Length)
            throw new InvalidDataException("请在 capabilities 数组中列出模块功能，每项填写一次。");
        var flags = PluginCapabilities.None;
        foreach (var item in list.EnumerateArray())
        {
            var name = item.ValueKind == JsonValueKind.String ? item.GetString() : null;
            var flag = Capabilities.FirstOrDefault(c => c.Name == name).Flag;
            if (flag == PluginCapabilities.None)
                throw new InvalidDataException("capabilities 可填写 actions、fileDrop、textDrop、compactNotices 和 moduleLayout。");
            if ((flags & flag) != 0) throw new InvalidDataException("请移除 capabilities 中的重复项。");
            flags |= flag;
        }
        return flags;
    }

    internal static bool Valid(PluginIdentity info) => !string.IsNullOrEmpty(info.Id) &&
        CardFile.ValidId(info.Id) && !info.Id.StartsWith("shared.", StringComparison.Ordinal) &&
        InvalidLabel(info.Title, info.Author, info.Summary) == null &&
        ValidVersion(info.Version) && IsHash(info.Sha256) && IsHash(info.PackageHash) &&
        (info.MinimumHostVersion == null ? info.Capabilities == PluginCapabilities.None :
            ValidMinimum(info.MinimumHostVersion) && ValidRequirements(info.MinimumHostVersion, info.Capabilities));

    private static bool ValidRequirements(string minimum, PluginCapabilities features) =>
        (features & ~(PluginCapabilities.Actions | PluginCapabilities.FileDrop | PluginCapabilities.TextDrop | AddedIn260)) == 0 &&
        ((features & AddedIn260) == 0 || Version.Parse(minimum) >= new Version(2, 6, 0));

    private static bool ValidMinimum(string value) =>
        ValidVersion(value) && Version.Parse(value) >= FirstVersionWithCapabilities;

    internal static bool ValidVersion(string? version) =>
        version is { Length: >= 5 and <= 17 } && version.Split('.') is [var major, var minor, var patch] &&
        Part(major) && Part(minor) && Part(patch);

    internal static bool IsHash(string? hash) => hash is { Length: 64 } && hash.All(char.IsAsciiHexDigitLower);
    private static bool Part(string value) => value.Length is >= 1 and <= 5 &&
        (value.Length == 1 || value[0] != '0') && value.All(char.IsAsciiDigit) &&
        ushort.TryParse(value, NumberStyles.None, CultureInfo.InvariantCulture, out _);
    internal static string? InvalidLabel(string? title, string? author, string? summary) =>
        !Label(title, 40) ? "title" : !Label(author, 60) ? "author" :
        summary != "" && !Label(summary, 160) ? "summary" : null;

    private static bool Label(string? value, int max) => !string.IsNullOrWhiteSpace(value) &&
        value.Length <= max * 2 && value == value.Trim() && value.EnumerateRunes().Count() <= max && CardFile.Plain(value);

    private static string Digest(byte[] bytes) => Convert.ToHexStringLower(SHA256.HashData(bytes));

    private static void CheckActivityVersion(PluginMetadata module, string? minimum)
    {
        if (module.NeedsHost2100 && (!ValidMinimum(minimum ?? "") || Version.Parse(minimum!) < new Version(2, 10, 0)))
            throw new InvalidDataException("使用模块活动或新版界面接口时，请在 module.json 中将 minimumHostVersion 设为 2.10.0 或更高版本。");
    }

    private static readonly JsonSerializerOptions PackageJson = new()
    {
        DefaultIgnoreCondition = JsonIgnoreCondition.WhenWritingNull
    };

    public static byte[] Pack(byte[] dll, string author, string version) => Pack(dll, author, version, null, null);

    public static byte[] Pack(byte[] dll, string author, string version, string? minimumHostVersion, string[]? capabilities)
    {
        if (minimumHostVersion == null && capabilities != null)
            throw new InvalidDataException("请在 module.json 中为 capabilities 填写 minimumHostVersion。");
        if (minimumHostVersion != null) capabilities ??= [];
        if (dll.Length is 0 or > MaxPayload) throw new InvalidDataException("DLL 最大为 8 MiB。");
        var module = PluginMetadata.Read(dll);
        CheckActivityVersion(module, minimumHostVersion);
        if (module.NeedsHost290 && (!ValidMinimum(minimumHostVersion ?? "") ||
            Version.Parse(minimumHostVersion!) < new Version(2, 9, 0)))
            throw new InvalidDataException("使用通知类型或打开模块设置的新接口时，请在 module.json 中将 minimumHostVersion 设为 2.9.0 或更高版本。");
        if (module.NeedsIndicatorSdk && (!ValidMinimum(minimumHostVersion ?? "") ||
            Version.Parse(minimumHostVersion!) < new Version(2, 7, 0)))
            throw new InvalidDataException("使用紧凑指示新接口时，请在 module.json 中将 minimumHostVersion 设为 2.7.0 或更高版本。");
        var bytes = JsonSerializer.SerializeToUtf8Bytes(new
        {
            format = minimumHostVersion == null ? 1 : 2, platform = Platform, id = module.Id,
            title = module.Title, author, version, summary = module.Summary, sha256 = Digest(dll),
            payload = dll, minimumHostVersion, capabilities
        }, PackageJson);
        _ = ParseOwned(bytes, null);
        return bytes;
    }
}
