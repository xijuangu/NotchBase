using System.Text;

namespace NotchBase.Core;

public static class LocalPaths
{
    private static readonly UTF8Encoding StrictUtf8 = new(false, true);
    public static StringComparer PathComparer => StringComparer.OrdinalIgnoreCase;

    public const int MaxDropItems = 128;

    public static IReadOnlyList<string> DroppedFiles(IReadOnlyList<string> paths)
    {
        if (paths.Count is 0 or > MaxDropItems) throw new InvalidDataException();
        var seen = new HashSet<string>(PathComparer);
        var files = new List<string>();
        var checkedPaths = new HashSet<string>(PathComparer);
        foreach (string path in paths)
        {
            if (!ValidPath(path) || path.Length >= 32768 || path.StartsWith("//", StringComparison.Ordinal))
                throw new InvalidDataException();
            string full = Path.TrimEndingDirectorySeparator(Path.GetFullPath(path));
            if (!seen.Add(full)) continue;
            // Walk from the drive inwards. Probing the leaf first could already
            // follow a junction to a network location.
            string root = Path.GetPathRoot(full)!;
            if (OperatingSystem.IsWindows() &&
                new DriveInfo(root).DriveType is DriveType.Network or DriveType.Unknown or DriveType.NoRootDirectory)
                throw new InvalidDataException();
            for (int start = root.Length; ; )
            {
                int next = full.IndexOf(Path.DirectorySeparatorChar, start);
                string item = next < 0 ? full : full[..next];
                if (checkedPaths.Add(item))
                {
                    FileAttributes attributes;
                    try { attributes = File.GetAttributes(item); }
                    catch (Exception e) when (e is IOException or UnauthorizedAccessException)
                    { throw new InvalidDataException(null, e); }
                    if ((attributes & FileAttributes.ReparsePoint) != 0) throw new InvalidDataException();
                }
                if (next < 0) break;
                start = next + 1;
            }
            files.Add(full);
        }
        return files.AsReadOnly();
    }

    public static bool ValidPath(string? path)
    {
        if (string.IsNullOrEmpty(path) || path.Contains('\0') || !Path.IsPathFullyQualified(path)) return false;
        if (OperatingSystem.IsWindows() && (path.Length < 3 || !char.IsAsciiLetter(path[0]) ||
            path[1] != ':' || path[2] is not ('\\' or '/') || path.AsSpan(2).Contains(':'))) return false;
        // Reject unpaired UTF-16 before file or JSON APIs can replace it with U+FFFD.
        try { _ = StrictUtf8.GetByteCount(path); return true; }
        catch (EncoderFallbackException) { return false; }
    }
}
