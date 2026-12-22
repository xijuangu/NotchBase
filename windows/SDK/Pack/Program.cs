using System.Text.Json;
using NotchBase.Core;

if (args.Length is not (3 or 4))
{
    Console.Error.WriteLine("Usage: Pack <module.dll> <module.json | author version> <output.notchplugin>");
    return 2;
}
try
{
    var input = args[0];
    var output = args[^1];
    bool publish = args.Length == 3 && output == "--publish";
    if ((!publish && !PluginFile.IsPluginPath(output)) || !Path.GetExtension(input).Equals(".dll", StringComparison.OrdinalIgnoreCase))
        throw new InvalidDataException("Choose a local DLL and a .notchplugin output file.");
    using var stream = File.OpenRead(input);
    if (stream.Length is <= 0 or > PluginFile.MaxPayload) throw new InvalidDataException("DLL size limit: 8 MiB.");
    var dll = new byte[(int)stream.Length];
    stream.ReadExactly(dll);
    if (stream.ReadByte() != -1) throw new IOException("Source changed during packaging. Please retry.");
    var (author, version) = args.Length == 3 ? ReadProject(args[1], dll) : (args[1], args[2]);
    var package = PluginFile.Pack(dll, author, version);
    var info = PluginFile.Parse(package).Info;
    if (publish)
    {
        // Both path components have already passed the same ID and version checks as the desktop app.
        output = Path.Combine(Path.GetDirectoryName(Path.GetFullPath(args[1]))!, $"{info.Id}-{info.Version}.notchplugin");
        if (!PluginFile.IsPluginPath(output)) throw new InvalidDataException("Select a local project directory.");
    }
    Save(output, package);
    if (publish)
        Save(output + ".sha256", System.Text.Encoding.ASCII.GetBytes($"{info.PackageHash}  {Path.GetFileName(output)}\n"));
    Console.WriteLine($"{info.Title}  {info.Id}  v{info.Version}  {PluginFile.Platform}");
    if (publish || args.Length == 4) Console.WriteLine($"SHA-256  {info.PackageHash}  {output}");
    return 0;
}
catch (Exception e) when (e is InvalidDataException or IOException or ArgumentException or UnauthorizedAccessException or JsonException)
{
    Console.Error.WriteLine(e.Message);
    return 1;
}

static void Save(string path, byte[] bytes)
{
    var temp = Path.Combine(Path.GetDirectoryName(path)!, $".{Guid.NewGuid():N}.tmp");
    try
    {
        using (var file = new FileStream(temp, FileMode.CreateNew, FileAccess.Write, FileShare.None))
            file.Write(bytes);
        File.Move(temp, path, true);
    }
    finally { if (File.Exists(temp)) File.Delete(temp); }
}

static (string Author, string Version) ReadProject(string path, byte[] dll)
{
    using var input = File.OpenRead(path);
    if (input.Length is 0 or > 16384) throw new InvalidDataException("module.json must be 1 to 16384 bytes.");
    var bytes = new byte[input.Length];
    input.ReadExactly(bytes);
    var json = bytes.AsMemory(bytes.AsSpan().StartsWith(System.Text.Encoding.UTF8.Preamble) ? 3 : 0);
    using var document = JsonDocument.Parse(json, new JsonDocumentOptions { MaxDepth = 2, AllowDuplicateProperties = false });
    var root = document.RootElement;
    if (root.ValueKind != JsonValueKind.Object || root.EnumerateObject().Count() != 6)
        throw new InvalidDataException("module.json requires id, title, summary, author, version and type.");
    string Field(string name) => root.TryGetProperty(name, out var value) && value.ValueKind == JsonValueKind.String
        ? value.GetString()! : throw new InvalidDataException($"Expected string field '{name}' in module.json.");

    // Read PE metadata only. Loading the assembly is reserved for trusted dev and test runs.
    var declaration = PluginMetadata.Read(dll);
    if (Field("id") != declaration.Id || Field("title") != declaration.Title ||
        Field("summary") != declaration.Summary || Field("type") != declaration.TypeName)
        throw new InvalidDataException("Match id, title, summary and the fully qualified type in module.json to Module.cs.");
    return (Field("author"), Field("version"));
}
