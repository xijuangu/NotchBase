using System.Text;

namespace NotchBase.Core;

public static class DropText
{
    private const int MaxBytes = 64 * 1024;
    private static readonly UTF8Encoding StrictUtf8 = new(false, true);

    public static bool IsAccepted(string? text)
    {
        if (text is null || text.Length > MaxBytes || string.IsNullOrWhiteSpace(text)) return false;
        foreach (char ch in text)
            if (char.IsControl(ch) && ch is not ('\r' or '\n' or '\t')) return false;
        try { return StrictUtf8.GetByteCount(text) <= MaxBytes; }
        catch (EncoderFallbackException) { return false; }
    }
}
