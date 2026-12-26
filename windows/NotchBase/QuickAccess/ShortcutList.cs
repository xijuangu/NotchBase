using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Security.Cryptography;
using System.Text;

namespace NotchBase.QuickAccess;

// Item identity is the local path. Missing files remain listed so they can be
// reconnected or removed by the user without probing the disk during startup.
internal sealed class ShortcutList(IReadOnlyList<string> saved, Func<IReadOnlyList<string>, bool> write)
{
    private static readonly StringComparer Paths = StringComparer.OrdinalIgnoreCase;
    private static readonly UTF8Encoding Utf8 = new(false, true);
    public IReadOnlyList<string> Items { get; private set; } = saved.Where(Local).Distinct(Paths).ToArray();
    private static bool Local(string? path)
    {
        if (path is not { Length: >= 3 and < 32768 } || !char.IsAsciiLetter(path[0]) ||
            path[1] != ':' || path[2] is not ('\\' or '/') || path.AsSpan(2).ContainsAny(':', '\0')) return false;
        try { _ = Utf8.GetByteCount(path); return true; }
        catch (EncoderFallbackException) { return false; }
    }

    public bool Add(IReadOnlyList<string> selection)
    {
        if (selection.Count == 0) return false;
        if (!selection.All(Local)) throw new InvalidDataException("请选择本机文件或文件夹。");
        return Save(selection.Concat(Items).Distinct(Paths).ToArray());
    }

    public bool Remove(string path) => Items.Contains(path, Paths) &&
        Save(Items.Where(p => !Paths.Equals(p, path)).ToArray());

    private bool Save(IReadOnlyList<string> next)
    {
        if (!write(next)) return false;
        Items = next;
        return true;
    }

    public const string AddFiles = "添加应用或文件…", AddFolders = "添加文件夹…";

    public static string Name(string path)
    {
        var leaf = path.TrimEnd('\\', '/');
        int start = Math.Max(leaf.LastIndexOf('\\'), leaf.LastIndexOf('/')) + 1;
        return start == 0 ? path : leaf[start..];
    }

    // Menu IDs must survive a move. Only the user-facing label is shortened;
    // the full original path is used for execution and never exposed as an ID.
    public IReadOnlyList<(string Id, string Title, string Path)> Actions()
    {
        var titles = new HashSet<string> { AddFiles, AddFolders };
        var result = new List<(string, string, string)>(6);
        foreach (var path in Items.Take(6))
        {
            var name = new StringBuilder();
            foreach (var rune in Name(path).EnumerateRunes())
            {
                if (rune == Rune.ReplacementChar || rune.Value is 0x034f or 0x115f or 0x1160 or 0x3164 or 0xffa0)
                    continue;
                if (Rune.IsLetterOrDigit(rune) || Rune.IsSymbol(rune) || Rune.IsPunctuation(rune) ||
                    name.Length != 0 && Rune.GetUnicodeCategory(rune) is UnicodeCategory.SpaceSeparator or
                        UnicodeCategory.NonSpacingMark or UnicodeCategory.EnclosingMark or UnicodeCategory.SpacingCombiningMark)
                    name.Append(rune.ToString());
            }
            string label = name.ToString().Trim();
            if (label.Length == 0) label = "入口";
            string title = Shorten(label, 40);
            for (int index = 2; !titles.Add(title); index++)
            {
                string suffix = $" · {index}";
                title = Shorten(label, 40 - suffix.Length) + suffix;
            }
            // Match the case-insensitive identity used when selecting the same path again.
            string id = "open-" + Convert.ToHexString(SHA256.HashData(Utf8.GetBytes(path.ToUpperInvariant())));
            result.Add((id, title, path));
        }
        return result;
    }

    private static string Shorten(string text, int limit)
    {
        if (text.Length <= limit) return text;
        int end = limit - 1;
        if (char.IsHighSurrogate(text[end - 1])) end--;
        return text[..end].TrimEnd() + "…";
    }
}
