using System.Text.Json;
using NotchBase.Core;

internal static class FileSelectionChecks
{
    public static void Run(Action<bool, string> check)
    {
        var folder = Directory.CreateTempSubdirectory("nb-file-checks-");
        try
        {
            string root = Path.Combine(folder.FullName, "资料").PadRight(180, 'a');
            Directory.CreateDirectory(root);
            string old = Path.Combine(root, "附件").PadRight(256, 'b') + ".txt";
            string original = old + "-REAL-ORIGX.txt";
            string other = Path.Combine(root, "另一份").PadRight(260, 'c');
            File.WriteAllText(old, "old");
            File.WriteAllText(original, "original");
            File.WriteAllText(other, "other");
            string file = Path.Combine(folder.FullName, "file-shelf.json");
            File.WriteAllText(file, JsonSerializer.Serialize(new[] { old }));
            var disk = new StateStore(folder.FullName);
            var shelf = new Shelves(disk.Load(), disk);
            check(shelf.Paths.SequenceEqual([old]) && shelf.NeedsReselection(old),
                "a restored 2.0.0 boundary name needs review, even with an existing file");
            shelf.AddFiles([original, other]);
            check(!shelf.NeedsReselection(original) && !shelf.NeedsReselection(other) &&
                  shelf.Paths.Any(shelf.NeedsReselection), "new arrivals are usable, ambiguous batches remain blocked");
            shelf.MoveFileFirst(old);
            check(shelf.NeedsReselection(old), "reordering cannot confirm an older path");
            shelf.AddFiles([old]);
            shelf = new Shelves(disk.Load(), disk);
            check(shelf.Paths.SequenceEqual([old, original, other]) && !shelf.Paths.Any(shelf.NeedsReselection),
                "explicitly selected boundary files remain usable after relaunch");
            File.WriteAllText(Path.Combine(folder.FullName, "settings.json"), "{");
            shelf = new Shelves(disk.Load(), disk);
            shelf.SetRestoration(Workspace.Files, true);
            check(shelf.NeedsReselection(old) && !shelf.NeedsReselection(original),
                "recovery checks pre-existing paths after opt-in");
            shelf.RemoveFiles([old, other]);
            shelf.AddFiles([other]);
            shelf = new Shelves(disk.Load(), disk);
            check(shelf.Paths.SequenceEqual([other, original]) && !shelf.NeedsReselection(other),
                "removing all unverified entries permits a freshly selected 260-character path");
            // A real 260-unit file chosen while restoration is off has an explicit source.
            var localStore = new StateStore(Path.Combine(folder.FullName, "without-restore"));
            var localSettings = localStore.Load();
            var local = new Shelves(localSettings, localStore);
            local.SetRestoration(Workspace.Files, false);
            local.AddFiles([old]);
            local.SetRestoration(Workspace.Files, true);
            local = new Shelves(localStore.Load(), localStore);
            check(local.Paths.SequenceEqual([old]) && !local.NeedsReselection(old),
                "enabling restoration keeps an explicitly chosen boundary path after relaunch");
            check(File.ReadAllText(old) == "old" && File.ReadAllText(original) == "original",
                "review and removal leave both originals untouched");
        }
        finally { folder.Delete(true); }
    }
}
