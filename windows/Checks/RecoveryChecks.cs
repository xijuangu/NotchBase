using System.Text;
using NotchBase.Core;

internal static class RecoveryChecks
{
    public static void Run(Action<bool, string> check, SharedCard clock)
    {
        var sandbox = Directory.CreateTempSubdirectory("notchbase-recovery-");
        try
        {
            Settings(sandbox.CreateSubdirectory("configuration").FullName, check, clock);
            Lists(sandbox.CreateSubdirectory("shelves").FullName, check);
            Failures(sandbox.CreateSubdirectory("failure").FullName, check);
        }
        finally { sandbox.Delete(true); }
    }

    private static void Settings(string folder, Action<bool, string> check, SharedCard clock)
    {
        var disk = new StateStore(folder);
        var path = Path.Combine(folder, "settings.json");
        var backup = Path.Combine(folder, "settings.recovered.json");
        var damaged = new Preferences
        {
            Shortcuts = [null!, folder, "relative"],
            Order = [null!, new() { Id = Workspace.Text, Page = 1 }, new() { Id = Workspace.Text },
                new() { Id = "shared.broken", Enabled = false }, new() { Id = "org.private.tool", Page = 1 }],
            Cards = new() { [clock.ModuleId] = Encoding.UTF8.GetString(CardFile.Encode(clock)),
                ["shared.broken"] = "{", ["shared.empty"] = null! },
            ExtensionData = new() { ["test.empty"] = null!, ["test.card"] = new() { ["keep"] = "ok", ["bad"] = null! } }
        };
        disk.Save(damaged);
        var original = File.ReadAllBytes(path);
        var prefs = disk.Load();
        var model = new Workspace(prefs);
        check(prefs.Shortcuts.SequenceEqual([folder]) && model.Find(Workspace.Text)?.Page == 1, "keep usable settings");
        check(model.Cards.Count == 1 && model.Cards.ContainsKey(clock.ModuleId), "isolate a damaged shared card");
        check(prefs.Order.All(item => item.Id != "shared.broken") && prefs.Order.Any(item => item.Id == "org.private.tool"),
            "clear obsolete shared placements while keeping personal modules");
        check(prefs.ExtensionData.Count == 1 && prefs.ExtensionData["test.card"].Single().Value == "ok", "recover extension values");
        disk.Save(prefs);
        check(disk.RecoveryNotices.Count == 1 && original.SequenceEqual(File.ReadAllBytes(backup)), "preserve exact original settings");
        File.WriteAllText(path, "{");
        check(new StateStore(folder).Load().Pages == 2 && File.ReadAllText(backup) == "{", "unreadable settings get one backup");
        File.WriteAllText(path, """{"Schema":42}""");
        bool refused = false;
        try { disk.Load(); }
        catch (InvalidDataException) { refused = true; }
        check(refused && File.ReadAllText(backup) == "{" && File.ReadAllText(path).Contains("42"), "preserve future schemas");
    }

    private static void Lists(string folder, Action<bool, string> check)
    {
        var disk = new StateStore(folder);
        var path = Path.Combine(folder, Workspace.Text + ".json");
        File.WriteAllText(path, "[null,\"saved\"]");
        var prefs = disk.Load();
        var shelf = new Shelves(prefs, disk);
        check(shelf.Texts.SequenceEqual(["saved"]) && disk.RecoveryNotices.Count == 1, "recover text around null entries");
        shelf.AddFiles([folder]);
        File.WriteAllText(path, "[\"unfinished");
        shelf = new Shelves(prefs, disk);
        bool protectedText = false;
        try { shelf.PutText("fresh"); }
        catch (InvalidDataException) { protectedText = true; }
        check(protectedText && File.ReadAllText(path) == "[\"unfinished" && shelf.Paths.Single() == folder,
            "damaged shelf stays untouched while other modules load");
        shelf.SetRestoration(Workspace.Text, false);
        check(!File.Exists(path) && !Directory.EnumerateFiles(folder, "*recovered*").Any(), "opt out removes the only shelf copy");
        shelf.SetRestoration(Workspace.Text, true);
        for (int n = 0; n < 10; n++) shelf.PutText("entry " + n);
        prefs.TextCapacity = 6;
        shelf.PutText("edited", "entry 3");
        shelf.PutText("entry 0");
        check(shelf.Texts.Count == 10 && shelf.Texts.Contains("edited"), "lowering capacity keeps earlier entries on edit and reorder");
        shelf.PutText("new entry");
        check(shelf.Texts.Count == 6, "apply a lower capacity on addition");
        shelf.Undo();
        check(new Shelves(prefs, disk).Texts.Count == 10, "undo capacity trim persists");
    }

    private static void Failures(string folder, Action<bool, string> check)
    {
        var disk = new StateStore(folder);
        var prefs = disk.Load();
        var shelf = new Shelves(prefs, disk);
        shelf.PutText("keep");
        shelf.AddFiles([folder]);
        disk.Save(prefs);

        // A directory at the target reliably prevents replacement even on administrator accounts.
        void FailWrite(string name, Action action)
        {
            var target = Path.Combine(folder, name + ".json");
            File.Move(target, target + ".saved");
            Directory.CreateDirectory(target);
            bool failed = false;
            try { action(); }
            catch (Exception ex) when (ex is IOException or UnauthorizedAccessException) { failed = true; }
            finally { Directory.Delete(target); File.Move(target + ".saved", target); }
            check(failed && !Directory.EnumerateFiles(folder, "*.tmp").Any(), "surface failed write and clean temp file");
        }

        FailWrite("settings", () => shelf.SetRestoration(Workspace.Text, false));
        FailWrite("settings", () => shelf.SetRestoration(Workspace.Files, false));
        var reopened = new Shelves(disk.Load(), disk);
        check(prefs.RestoreText && prefs.RestoreFiles && reopened.Texts.Single() == "keep" && reopened.Paths.Single() == folder,
            "failed opt out preserves both lists on restart");
        FailWrite(Workspace.Text, () => shelf.SetRestoration(Workspace.Text, false));
        check(prefs.RestoreText && disk.Load().RestoreText, "failure deleting the shelf restores the saved preference");
        shelf.SetRestoration(Workspace.Text, false);
        FailWrite("settings", () => shelf.SetRestoration(Workspace.Text, true));
        check(!prefs.RestoreText && !disk.Load().RestoreText && !File.Exists(Path.Combine(folder, Workspace.Text + ".json"))
            && shelf.Texts.Single() == "keep", "failed opt in keeps memory only");
    }
}
