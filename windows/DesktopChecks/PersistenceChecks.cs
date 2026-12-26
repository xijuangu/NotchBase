using System;
using System.IO;
using NotchBase.Core;

namespace NotchBase.Desktop;

internal static class PersistenceChecks
{
    public static void Run(string folder)
    {
        var disk = new StateStore(folder);
        var model = Program.LocalWorkspace(new Preferences());
        var file = Path.Combine(folder, "settings.json");
        Directory.CreateDirectory(file); // A real replacement error, even on a privileged worker.

        var card = CardFile.Read(Path.GetFullPath("Examples/SharedCards/WorldClock.notchmodule"));
        var request = model.Preview(card);
        ExpectFailure(() => model.Install(request, disk));
        Program.Require(model.Find(card.ModuleId) == null && model.Cards.Count == 0, "failed import does not claim success");

        ExpectFailure(() => model.Change(Workspace.Links, null, disk));
        Program.Require(model.Active(Workspace.Links), "failed removal preserves active module");
        Directory.Delete(file);
        model.Install(request, disk);
        Program.Require(Program.LocalWorkspace(disk.Load()).Active(card.ModuleId), "retry installs reviewed copy");
        model.Change(Workspace.Links, null, disk);
        Program.Require(Program.LocalWorkspace(disk.Load()).Find(Workspace.Links) is { Removed: true }, "removal persists");

        // Upgrade access is conditional on the original records. Check with the
        // files locked so an accidental read, rewrite or deletion would fail.
        using var host = new DesktopHost(disk, testing: true);
        Program.Require(!host.HasLegacyRecords, "no records for fresh installs");
        foreach (var name in new[] { "text-shelf.json", "file-shelf.json" })
        {
            var path = Path.Combine(folder, name);
            byte[] bytes = "[\"旧版记录\"]"u8.ToArray();
            File.WriteAllBytes(path, bytes);
            using (File.Open(path, FileMode.Open, FileAccess.Read, FileShare.None))
            {
                Program.Require(host.HasLegacyRecords, "legacy record visible from file metadata only");
                Program.Require(host.Commit(), "saving preferences leaves the locked record untouched");
            }
            Program.Require(File.ReadAllBytes(path).AsSpan().SequenceEqual(bytes), "original record retained");
            File.Delete(path);
            Program.Require(!host.HasLegacyRecords, "no action after records are moved");
        }
    }

    private static void ExpectFailure(Action operation)
    {
        try { operation(); }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { return; }
        throw new InvalidOperationException("Expected persistence failure");
    }
}
