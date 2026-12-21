using System;
using System.IO;
using NotchBase.Core;

namespace NotchBase.Desktop;

internal static class PersistenceChecks
{
    public static void Run(string folder)
    {
        var disk = new StateStore(folder);
        var model = new Workspace(new Preferences());
        var shelf = new Shelves(model.Settings, disk);
        shelf.PutText("  非空白草稿  ");
        var file = Path.Combine(folder, "settings.json");
        Directory.CreateDirectory(file); // A real replacement error, even on a privileged worker.

        var card = CardFile.Read(Path.GetFullPath("Examples/SharedCards/WorldClock.notchmodule"));
        var request = model.Preview(card);
        ExpectFailure(() => model.Install(request, disk));
        Program.Require(model.Find(card.ModuleId) == null && model.Cards.Count == 0, "failed import does not claim success");

        ExpectFailure(() => model.Change(Workspace.Text, null, disk, () => shelf.Clear(Workspace.Text)));
        Program.Require(model.Active(Workspace.Text) && shelf.Texts.Count == 1, "failed removal preserves shelf");
        Directory.Delete(file);
        model.Install(request, disk);
        Program.Require(new Workspace(disk.Load()).Active(card.ModuleId), "retry installs reviewed copy");
        ExpectFailure(() => model.Change(Workspace.Text, null, disk, () => throw new IOException("busy")));
        Program.Require(model.Active(Workspace.Text) && new Workspace(disk.Load()).Active(Workspace.Text),
            "cleanup failure restores module visibility on disk and in memory");
        model.Change(Workspace.Text, null, disk, () => shelf.Clear(Workspace.Text));
        Program.Require(!model.Active(Workspace.Text) && new Shelves(disk.Load(), disk).Texts.Count == 0, "removal clears local copy");
    }

    private static void ExpectFailure(Action operation)
    {
        try { operation(); }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { return; }
        throw new InvalidOperationException("Expected persistence failure");
    }
}
