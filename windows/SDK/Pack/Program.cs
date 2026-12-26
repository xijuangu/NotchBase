using System.Text;
using System.Text.Json;
using NotchBase.Core;

if (args.Length is not (3 or 4) && args is not ["--sources", _])
{
    Console.Error.WriteLine("Usage: Pack <module.dll> <module.json | author version> <output.notchplugin>");
    return 2;
}
try
{
    if (args is ["--sources", var manifest])
    {
        using var project = Project(manifest);
        foreach (var source in Sources(project.RootElement)) Console.WriteLine(source);
        return 0;
    }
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
    var declaration = PluginMetadata.Read(dll, inspectCapabilities: true);
    var package = args.Length == 3 ? PackProject(args[1], dll, declaration) : PluginFile.Pack(dll, args[1], args[2]);
    var info = PluginFile.Parse(package).Info;
    CheckCapabilities(declaration, info);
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
catch (Exception e) when (e is InvalidDataException or IOException or ArgumentException or UnauthorizedAccessException
    or JsonException or InvalidOperationException)
{
    Console.Error.WriteLine(e.Message);
    return 1;
}

static void CheckCapabilities(PluginMetadata declaration, PluginIdentity info)
{
    var (implemented, complete) = declaration.Capabilities;
    var missing = PluginFile.CapabilityNames(implemented & ~info.Capabilities);
    var extra = complete ? PluginFile.CapabilityNames(info.Capabilities & ~implemented) : [];
    if (missing.Length == 0 && extra.Length == 0) return;
    var minimum = (implemented & (PluginCapabilities.CompactNotices | PluginCapabilities.ModuleLayout)) != 0
        ? "2.6.0" : "2.5.0";
    string version = info.MinimumHostVersion == null || Version.Parse(info.MinimumHostVersion) < Version.Parse(minimum)
        ? $" set minimumHostVersion to {minimum} or later and" : "";
    string add = missing.Length > 0 ? $" Add {string.Join(", ", missing)}." : "";
    string remove = extra.Length > 0 ? $" Remove {string.Join(", ", extra)}." : "";
    string suggested = complete ? $" Use {JsonSerializer.Serialize(PluginFile.CapabilityNames(implemented))}." : "";
    throw new InvalidDataException($"In module.json,{version} update capabilities.{add}{remove}{suggested}");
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

static JsonDocument Project(string path)
{
    using var input = File.OpenRead(path);
    if (input.Length is 0 or > 16384) throw new InvalidDataException("module.json must be 1 to 16384 bytes.");
    var bytes = new byte[input.Length];
    input.ReadExactly(bytes);
    var json = bytes.AsMemory(bytes.AsSpan().StartsWith(Encoding.UTF8.Preamble) ? 3 : 0);
    return ReadManifest(json);
}

// A project can name sibling C# files, never directories, scripts, wildcards or MSBuild inputs.
// This author-only field never becomes part of the .notchplugin manifest.
static IReadOnlyList<string> Sources(JsonElement root)
{
    if (root.ValueKind != JsonValueKind.Object) throw new InvalidDataException("Expected an object in module.json.");
    if (!root.TryGetProperty("sources", out var sources)) return [];
    const string error = "module.json sources must list 1 to 128 distinct local .cs files including Module.cs.";
    if (sources.ValueKind != JsonValueKind.Array || sources.GetArrayLength() is 0 or > 128)
        throw new InvalidDataException(error);
    var names = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
    foreach (var source in sources.EnumerateArray())
    {
        if (source.ValueKind != JsonValueKind.String || source.GetString() is not { Length: >= 4 and <= 128 } name ||
            !name.EndsWith(".cs", StringComparison.Ordinal) || !char.IsAsciiLetterOrDigit(name[0]) ||
            !name.All(c => char.IsAsciiLetterOrDigit(c) || c is '-' or '_' or '.') ||
            name.Contains(".."))
            throw new InvalidDataException($"module.json sources[{names.Count}] needs a local ASCII file name like TaskList.cs. " +
                "Start with a letter or digit. Use letters, digits, '-', '_' or single dots, up to 128 characters.");
        if (System.Text.RegularExpressions.Regex.IsMatch(name, @"^(CON|AUX|PRN|NUL|LPT[0-9]|COM[0-9])\.",
                System.Text.RegularExpressions.RegexOptions.IgnoreCase | System.Text.RegularExpressions.RegexOptions.CultureInvariant))
            throw new InvalidDataException($"module.json sources[{names.Count}] uses a reserved Windows file name. Rename the file and its entry.");
        if (!names.Add(name))
            throw new InvalidDataException($"module.json sources[{names.Count}] repeats a file name. List each file once, ignoring case.");
    }
    if (!names.Contains("Module.cs")) throw new InvalidDataException(error);
    return names.ToArray();
}

static byte[] PackProject(string path, byte[] dll, PluginMetadata declaration)
{
    using var document = Project(path);
    var root = document.RootElement;
    _ = Sources(root);
    foreach (var field in root.EnumerateObject())
        if (field.Name is not ("id" or "title" or "summary" or "author" or "version" or "type" or
                "minimumHostVersion" or "capabilities" or "sources"))
            throw new InvalidDataException($"Unknown field '{field.Name}' in module.json.");
    static string Text(JsonElement value, string name)
    {
        if (value.ValueKind != JsonValueKind.String)
            throw new InvalidDataException($"Expected a string for '{name}' in module.json.");
        try { return value.GetString()!; }
        catch (InvalidOperationException error)
        {
            throw new InvalidDataException($"Check the Unicode text in '{name}' in module.json.", error);
        }
    }
    string Field(string name) => Text(root.TryGetProperty(name, out var value) ? value : default, name);

    void Match(string name, string expected)
    {
        if (Field(name) != expected)
            throw new InvalidDataException($"Match '{name}' in module.json to the declaration in Module.cs.");
    }
    Match("id", declaration.Id);
    Match("title", declaration.Title);
    Match("summary", declaration.Summary);
    Match("type", declaration.TypeName);
    var minimum = root.TryGetProperty("minimumHostVersion", out _) ? Field("minimumHostVersion") : null;
    string[]? capabilities = null;
    if (root.TryGetProperty("capabilities", out var list))
    {
        if (list.ValueKind != JsonValueKind.Array)
            throw new InvalidDataException("Expected a string array for 'capabilities' in module.json.");
        capabilities = list.EnumerateArray().Select(item => Text(item, "capabilities")).ToArray();
    }
    var author = Field("author");
    if (PluginFile.InvalidLabel(declaration.Title, author, declaration.Summary) is { } label)
        throw new InvalidDataException($"Check the length of module.json field '{label}'. " +
            "Remove surrounding spaces, line breaks, variation selectors and zero-width characters.");
    return PluginFile.Pack(dll, author, Field("version"), minimum, capabilities);
}

static JsonDocument ReadManifest(ReadOnlyMemory<byte> json)
{
    try { return JsonDocument.Parse(json, new JsonDocumentOptions { MaxDepth = 2, AllowDuplicateProperties = false }); }
    catch (JsonException error)
    {
        if (error.LineNumber is not { } row || error.BytePositionInLine is not { } offset)
            throw new InvalidDataException($"module.json: {error.Message}", error);
        // JsonException counts UTF-8 bytes. Point to the character in the editor, even after a Chinese title.
        var line = json.Span;
        for (int i = 0; i < row; ++i) line = line[(line.IndexOf((byte)'\n') + 1)..];
        int column = Encoding.UTF8.GetCharCount(line[..Math.Min((int)offset, line.Length)]) + 1;
        throw new InvalidDataException($"module.json({row + 1},{column}): Check the JSON syntax.", error);
    }
}
