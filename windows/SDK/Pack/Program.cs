using NotchBase.Core;

if (args is not [var input, var author, var version, var output])
{
    Console.Error.WriteLine("Usage: Pack <module.dll> <author> <version> <output.notchplugin>");
    return 2;
}
try
{
    if (!PluginFile.IsPluginPath(output) || !Path.GetExtension(input).Equals(".dll", StringComparison.OrdinalIgnoreCase))
        throw new InvalidDataException("Choose a local DLL and a .notchplugin output file.");
    using var stream = File.OpenRead(input);
    if (stream.Length is <= 0 or > PluginFile.MaxPayload) throw new InvalidDataException("DLL size limit: 8 MiB.");
    var dll = new byte[(int)stream.Length];
    stream.ReadExactly(dll);
    if (stream.ReadByte() != -1) throw new IOException("Source changed during packaging. Please retry.");
    var package = PluginFile.Pack(dll, author, version);
    var info = PluginFile.Parse(package).Info;
    var temp = Path.Combine(Path.GetDirectoryName(output)!, $".{Guid.NewGuid():N}.tmp");
    try
    {
        using (var file = new FileStream(temp, FileMode.CreateNew, FileAccess.Write, FileShare.None))
            file.Write(package);
        File.Move(temp, output, true);
    }
    finally { if (File.Exists(temp)) File.Delete(temp); }
    Console.WriteLine($"{info.Title}  {info.Id}  v{info.Version}  {PluginFile.Platform}");
    Console.WriteLine($"SHA-256  {info.PackageHash}  {output}");
    return 0;
}
catch (Exception e) when (e is InvalidDataException or IOException or ArgumentException or UnauthorizedAccessException)
{
    Console.Error.WriteLine(e.Message);
    return 1;
}
