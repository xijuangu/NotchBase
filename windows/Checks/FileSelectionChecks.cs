using System.Text.Json;
using NotchBase.Core;

internal static class FileSelectionChecks
{
    public static void Run(Action<bool, string> check)
    {
        // The macOS system temp directory can be behind a symlink. Card imports
        // require a direct path through every parent, just like the example fixtures.
        var folder = Directory.CreateDirectory(Path.Combine(AppContext.BaseDirectory, $"nb-files-{Guid.NewGuid():N}"));
        try
        {
            string root = Path.Combine(folder.FullName, "资料").PadRight(180, 'a');
            Directory.CreateDirectory(root);
            string prefix = Path.Combine(root, "文件").PadRight(256, 'b') + ".txt";
            string original = prefix + "-完整🌏.txt";
            File.WriteAllText(prefix, "prefix");
            File.WriteAllText(original, "original");
            var dropped = LocalPaths.DroppedFiles([original, prefix, root, original, root + Path.DirectorySeparatorChar]);
            check(dropped.SequenceEqual([original, prefix, root]) && File.ReadAllText(dropped[0]) == "original",
                "drop keeps the original file beyond MAX_PATH and each local file or directory once, in order");
            void RejectDrop(params string[] paths)
            {
                try { LocalPaths.DroppedFiles(paths); }
                catch (InvalidDataException) { return; }
                throw new Exception("A bad file or too many items must cancel the entire drop.");
            }
            RejectDrop();
            RejectDrop(original, Path.Combine(root, "missing"));
            RejectDrop(original, "relative");
            RejectDrop(original, "//host/share/document");
            RejectDrop(original, @"\\host\share\document");
            RejectDrop(original, original + '\ud800');
            RejectDrop(original, original + '\0');
            // A junction can turn a drive-letter path into a network access.
            // Creating a test symlink on Windows may require developer mode.
            if (!OperatingSystem.IsWindows())
            {
                var link = Directory.CreateSymbolicLink(Path.Combine(folder.FullName, "alias"), root);
                RejectDrop(Path.Combine(link.FullName, Path.GetFileName(original)));
            }
            RejectDrop(Enumerable.Repeat(original, 129).ToArray());
            check(LocalPaths.DroppedFiles(Enumerable.Repeat(original, 128).ToArray()).SequenceEqual([original]),
                "up to 128 source items before deduplication");
            var disk = new StateStore(folder.FullName);
            File.WriteAllBytes(Path.Combine(folder.FullName, "settings.json"),
                JsonSerializer.SerializeToUtf8Bytes(new { Shortcuts = new[] { original, prefix, original.ToUpperInvariant() } }));
            var shortcuts = disk.Load().ExtensionLists[Workspace.Links]["Shortcuts"];
            check(shortcuts.SequenceEqual([original, prefix]) && File.ReadAllText(shortcuts[0]) == "original" &&
                File.ReadAllText(shortcuts[1]) == "prefix", "keep full shortcut paths distinct from 260-unit prefixes");
            foreach (string malformed in new[] { "a\ud800", "\udfff", "\ud800x\udfff", "x\0y" })
                check(!LocalPaths.ValidPath(Path.Combine(folder.FullName, malformed)),
                    "invalid text cannot select a different path");
            check(!LocalPaths.ValidPath(null) && !LocalPaths.ValidPath("relative"), "absolute path required");
            if (OperatingSystem.IsWindows())
                check(!LocalPaths.ValidPath(@"\\server\share\thing") && !LocalPaths.ValidPath(@"C:\file:stream")
                    && !LocalPaths.ValidPath(@"\\?\C:\folder\file"), "local drive paths only");

            string card = prefix + ".notchmodule";
            check(CardFile.IsCardPath(card) && CardFile.IsCardPath(prefix + ".NotchModule") &&
                !CardFile.IsCardPath(card + ".txt") && !CardFile.IsCardPath("relative.notchmodule") &&
                !CardFile.IsCardPath(@"\\server\share\a.notchmodule") && !CardFile.IsCardPath("//host/a.notchmodule") &&
                !CardFile.IsCardPath(prefix + "\ud800.notchmodule"), "card entry points agree on local paths and extensions");
            File.Copy(Path.GetFullPath("Examples/SharedCards/WorldClock.notchmodule"), card);
            check(CardFile.Read(card).Items.Any(i => i.Kind == "clock"), "read a long local shared card path");
        }
        finally { folder.Delete(true); }
    }
}
