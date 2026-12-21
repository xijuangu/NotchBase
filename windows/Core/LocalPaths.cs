using System.Text;

namespace NotchBase.Core;

public static class LocalPaths
{
    private static readonly UTF8Encoding StrictUtf8 = new(false, true);
    public static StringComparer PathComparer => StringComparer.OrdinalIgnoreCase;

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
