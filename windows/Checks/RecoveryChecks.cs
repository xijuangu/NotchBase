using System.Text;
using System.Text.Json;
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
            StaleWriter(sandbox.CreateSubdirectory("writers").FullName, check);
            PartialLists(sandbox.CreateSubdirectory("partial").FullName, check);
            DamagedSettings(sandbox.CreateSubdirectory("privacy").FullName, check);
            UnicodeText(sandbox.CreateSubdirectory("unicode").FullName, check);
            foreach (string id in new[] { Workspace.Text, Workspace.Files })
                InterruptedRemoval(sandbox.CreateSubdirectory("removal-" + id), id, check);
            TemporaryCopies(sandbox.CreateSubdirectory("staging").FullName, check);
            BlockedCleanup(sandbox.CreateSubdirectory("blocked-cleanup").FullName, check);
            ProtectedConfirmation(sandbox.CreateSubdirectory("protected-selection").FullName, check);
        }
        finally { sandbox.Delete(true); }
    }

    private static void ProtectedConfirmation(string folder, Action<bool, string> check)
    {
        string candidate = Path.Combine(folder, "file").PadRight(260, 'x');
        var path = Path.Combine(folder, "file-shelf.json");
        var partial = JsonSerializer.SerializeToUtf8Bytes(new[] { candidate, "relative" });
        File.WriteAllBytes(path, partial);
        var disk = new StateStore(folder);
        var settings = disk.Load();
        var shelf = new Shelves(settings, disk);
        bool refused = false;
        try { shelf.AddFiles([candidate]); }
        catch (InvalidDataException) { refused = true; }
        check(refused && !settings.FullFilePaths && shelf.NeedsReselection(candidate) &&
            !disk.Load().FullFilePaths && File.ReadAllBytes(path).SequenceEqual(partial),
            "a failed confirmation cannot mark a protected shelf as verified");
        var original = JsonSerializer.SerializeToUtf8Bytes(new[] { candidate });
        File.WriteAllBytes(path, original);
        settings = disk.Load();
        shelf = new Shelves(settings, disk);
        var oversized = Enumerable.Range(1, 8400).Select(n => Path.Combine(folder, n.ToString()).PadRight(1000, 'a'));
        refused = false;
        try { shelf.AddFiles(oversized.Prepend(candidate)); }
        catch (InvalidDataException) { refused = true; }
        check(refused && !settings.FullFilePaths && !disk.Load().FullFilePaths && shelf.NeedsReselection(candidate) &&
            shelf.Paths.SequenceEqual([candidate]) && File.ReadAllBytes(path).SequenceEqual(original),
            "a rejected file write rolls back its confirmation in the current and next session");
    }

    private static void BlockedCleanup(string folder, Action<bool, string> check)
    {
        var disk = new StateStore(folder);
        var settings = disk.Load();
        var shelf = new Shelves(settings, disk);
        shelf.PutText("retain on failure");
        var content = Path.Combine(folder, "text-shelf.json");
        var temp = content + $".{Guid.NewGuid():N}.tmp";
        using (File.Open(temp, FileMode.CreateNew, FileAccess.ReadWrite, FileShare.None))
        {
            bool failed = false;
            try { shelf.SetRestoration(Workspace.Text, false); }
            catch (IOException) { failed = true; }
            check(failed && settings.RestoreText && disk.Load().RestoreText && File.Exists(temp) &&
                File.Exists(content) && shelf.Texts.Single() == "retain on failure",
                "an active transaction prevents claiming successful opt-out and retains the last commit");
        }
        shelf.SetRestoration(Workspace.Text, false);
        check(!settings.RestoreText && !File.Exists(content) && !File.Exists(temp),
            "retry opt-out clears both the original list and the last abandoned write");
        shelf.SetRestoration(Workspace.Text, true);
        using (var oversized = File.OpenWrite(content)) oversized.SetLength(8 * 1024 * 1024 + 1);
        var reopened = new Shelves(disk.Load(), disk);
        bool refused = false;
        try { reopened.PutText("would lose data"); }
        catch (InvalidDataException) { refused = true; }
        check(refused && new FileInfo(content).Length == 8 * 1024 * 1024 + 1,
            "refuse to overwrite an oversized file without reading an unbounded stream");
        reopened.SetRestoration(Workspace.Text, false);
        check(!File.Exists(content), "the user can explicitly discard an unreadable large file");
    }

    private static void TemporaryCopies(string folder, Action<bool, string> check)
    {
        string Stage(string name)
        {
            var path = Path.Combine(folder, $"{name}.json.{Guid.NewGuid():N}.tmp");
            File.WriteAllText(path, "private transaction");
            return path;
        }
        var disk = new StateStore(folder);
        var prefs = disk.Load();
        var shelf = new Shelves(prefs, disk);
        shelf.PutText("committed");
        shelf.AddFiles([folder]);
        disk.Save(prefs);
        var saved = Stage(Workspace.Text);
        var paths = Stage(Workspace.Files);
        var config = Stage("settings");
        var unrelated = Stage("some-other-file");
        var invalid = Path.Combine(folder, Workspace.Text + ".json." + new string('x', 32) + ".tmp");
        File.WriteAllText(invalid, "unrelated");
        var directory = Directory.CreateDirectory(Path.Combine(folder, $"settings.json.{Guid.NewGuid():N}.tmp"));
        string? link = null;
        if (!OperatingSystem.IsWindows())
        {
            link = Path.Combine(folder, $"text-shelf.json.{Guid.NewGuid():N}.tmp");
            File.CreateSymbolicLink(link, unrelated);
        }
        var recovered = new StateStore(folder);
        var after = new Shelves(recovered.Load(), recovered);
        check(!File.Exists(saved) && !File.Exists(paths) && !File.Exists(config) &&
            after.Texts.Single() == "committed" && after.Paths.Single() == folder,
            "startup removes uncommitted copies and retains the last committed records");
        check(File.Exists(unrelated) && File.Exists(invalid) && Directory.Exists(directory.FullName) &&
            (link == null || File.Exists(link)), "leave similar names, directories and links untouched");

        saved = Stage(Workspace.Text);
        paths = Stage(Workspace.Files);
        after.SetRestoration(Workspace.Text, false);
        check(!File.Exists(saved) && File.Exists(paths) && after.Texts.Single() == "committed",
            "turning off text recovery clears only the text transactions");
        after.Clear(Workspace.Files);
        check(!File.Exists(paths) && File.Exists(invalid), "clear also removes pending file entries");
        saved = Stage(Workspace.Text);
        using (File.Open(Path.Combine(folder, "profile.lock"), FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.None))
        {
            var reader = new StateStore(folder);
            reader.Load();
            check(File.Exists(saved) && reader.RecoveryNotices.Count > 0, "busy profile keeps live transactions");
        }
        new StateStore(folder).Load();
        check(!File.Exists(saved), "an interrupted writer is cleaned up once the profile becomes available");

        saved = Stage(Workspace.Text);
        paths = Stage(Workspace.Files);
        using (File.Open(saved, FileMode.Open, FileAccess.ReadWrite, FileShare.None))
        {
            var reader = new StateStore(folder);
            reader.Load();
            check(File.Exists(saved) && !File.Exists(paths) && reader.RecoveryNotices.Count > 0,
                "an older active writer cannot block cleanup of unrelated stale transactions");
        }
        new StateStore(folder).Load();
        check(!File.Exists(saved), "release the last writer before discarding its incomplete copy");
    }

    private static void InterruptedRemoval(DirectoryInfo directory, string id, Action<bool, string> check)
    {
        var disk = new StateStore(directory.FullName);
        var model = new Workspace(disk.Load());
        var shelf = new Shelves(model.Settings, disk);
        shelf.AddFiles([directory.FullName]);
        shelf.PutText("temporary");
        var interrupted = directory.CreateSubdirectory("restart");
        var blocked = directory.CreateSubdirectory("busy");
        model.Change(id, null, disk, () =>
        {
            // Capture the precise on-disk state between confirmation and cleanup.
            foreach (var file in directory.GetFiles("*.json"))
            {
                file.CopyTo(Path.Combine(interrupted.FullName, file.Name));
                file.CopyTo(Path.Combine(blocked.FullName, file.Name));
            }
            shelf.Clear(id);
        });
        string pending = Path.Combine(interrupted.FullName, id + ".json");
        check(File.Exists(pending), "the interrupted profile reproduces an unfinished removal");
        var resumed = new StateStore(interrupted.FullName);
        var profile = new Workspace(resumed.Load());
        var restored = new Shelves(profile.Settings, resumed);
        check(profile.Find(id)?.Removed == true && !File.Exists(pending) &&
            (id == Workspace.Files ? restored.Paths : restored.Texts).Count == 0,
            "startup finishes a confirmed removal before a shelf can be added back");
        profile.Change(id, true, resumed);
        var after = new Shelves(resumed.Load(), resumed);
        check((id == Workspace.Files ? after.Paths : after.Texts).Count == 0 &&
            (id == Workspace.Files ? after.Texts : after.Paths).Count == 1,
            "re-adding an interrupted removal keeps only the other list");

        var delayed = new StateStore(blocked.FullName);
        Workspace waiting;
        Shelves before;
        string filePath = Path.Combine(blocked.FullName, id + ".json");
        using (File.Open(Path.Combine(blocked.FullName, "profile.lock"), FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.None))
        {
            waiting = new Workspace(delayed.Load());
            before = new Shelves(waiting.Settings, delayed);
            bool failed = false;
            try { waiting.Change(id, true, delayed); }
            catch (IOException) { failed = true; }
            check(failed && File.Exists(filePath) && !waiting.Active(id) && delayed.RecoveryNotices.Count > 0 &&
                (id == Workspace.Files ? before.Paths : before.Texts).Count == 0,
                "busy cleanup leaves the removed module hidden and its old data out of memory");
        }
        waiting.Change(id, true, delayed);
        var reloaded = new Shelves(delayed.Load(), delayed);
        check(waiting.Active(id) && !File.Exists(filePath) &&
            (id == Workspace.Files ? before.Paths : before.Texts).Count == 0 &&
            (id == Workspace.Files ? reloaded.Paths : reloaded.Texts).Count == 0,
            "retry completes pending cleanup before an empty shelf can reappear");
    }

    private static void UnicodeText(string folder, Action<bool, string> check)
    {
        var disk = new StateStore(folder);
        var shelf = new Shelves(disk.Load(), disk);
        const string original = "\t中文 \U0001F30F e\u0301\n";
        shelf.PutText(original);
        var path = Path.Combine(folder, "🌏.txt");
        shelf.AddFiles([path]);
        foreach (string value in new[] { "a\ud800", "\udfff", "\ud800x\udfff" })
        {
            var invalidPath = Path.Combine(folder, value);
            bool refusedPath = false;
            try { shelf.AddFiles([path, invalidPath]); }
            catch (InvalidDataException) { refusedPath = true; }
            check(refusedPath && !Shelves.ValidPath(invalidPath) && shelf.Paths.SequenceEqual([path]) &&
                new Shelves(disk.Load(), disk).Paths.SequenceEqual([path]),
                "unpaired UTF-16 in one path rejects the batch without changing the original files");
            var refused = false;
            try { shelf.PutText(value, original); }
            catch (InvalidDataException) { refused = true; }
            check(refused && !Shelves.ValidText(value) && shelf.Texts.Single() == original &&
                new Shelves(disk.Load(), disk).Texts.Single() == original,
                "invalid UTF-16 cannot replace a valid text on disk or in memory");
        }
        check(Shelves.ValidText(new string('a', 65532) + "\U0001F30F") &&
              !Shelves.ValidText(new string('a', 65533) + "\U0001F30F"),
              "valid surrogate pair uses four bytes at the size boundary");
    }

    private static void DamagedSettings(string folder, Action<bool, string> check)
    {
        var settingsPath = Path.Combine(folder, "settings.json");
        var textPath = Path.Combine(folder, Workspace.Text + ".json");
        var filesPath = Path.Combine(folder, Workspace.Files + ".json");
        var fresh = new StateStore(folder);
        var defaults = fresh.Load();
        check(defaults.RestoreFiles && defaults.RestoreText, "both lists restore by default on a new profile");
        var first = new Shelves(defaults, fresh);
        first.SetRestoration(Workspace.Text, false);
        first.SetRestoration(Workspace.Files, false);
        const string disabled = """{"RestoreText":false,"RestoreFiles":false""";
        foreach (var tail in new[] { "", ""","Pages":"x"}""", ""","Order":[{"Page":1}]}""" })
        {
            File.WriteAllText(settingsPath, disabled + tail);
            var disk = new StateStore(folder);
            var prefs = disk.Load();
            var shelf = new Shelves(prefs, disk);
            shelf.AddFiles([folder]);
            shelf.PutText("temporary");
            disk.Save(prefs);
            check(!File.Exists(textPath) && !File.Exists(filesPath) &&
                new StateStore(folder).Load() is { RestoreFiles: false, RestoreText: false } &&
                disk.RecoveryNotices.Any(n => n.Contains("退出恢复")),
                "unreadable preferences pause both recovery lists and explain how to resume");
        }
        File.WriteAllText(settingsPath, "{");
        File.WriteAllText(textPath, """["stored"]""");
        File.WriteAllText(filesPath, JsonSerializer.Serialize(new[] { folder }));
        var recovery = new StateStore(folder);
        var state = recovery.Load();
        var live = new Shelves(state, recovery);
        string current = Path.Combine(folder, "current");
        live.AddFiles([current]);
        live.PutText("memory");
        recovery.Save(state);
        check(File.ReadAllText(textPath) == """["stored"]""" &&
            File.ReadAllText(filesPath) == JsonSerializer.Serialize(new[] { folder }) &&
            live.Texts.SequenceEqual(["memory"]) && live.Paths.SequenceEqual([current]),
            "existing lists stay private and intact after a settings recovery");
        live.Clear(Workspace.Text);
        live.Clear(Workspace.Files);
        check(live.Texts.Count == 0 && live.Paths.Count == 0 && File.Exists(textPath) && File.Exists(filesPath),
            "clearing temporary session items leaves previously hidden data intact");
        live.AddFiles([current]);
        live.PutText("memory");
        live.SetRestoration(Workspace.Text, true);
        live.SetRestoration(Workspace.Files, true);
        var reboot = new Shelves(recovery.Load(), recovery);
        check(live.Texts.SequenceEqual(["memory", "stored"]) && live.Paths.SequenceEqual([current, folder]) &&
            reboot.Texts.SequenceEqual(live.Texts) && reboot.Paths.SequenceEqual(live.Paths),
            "explicit opt-in merges previously preserved lists with the session");
    }

    private static void PartialLists(string folder, Action<bool, string> check)
    {
        string[][] groups =
        [
            Enumerable.Range(1, 25).Select(n => "note " + n).ToArray(),
            ["note 1", new string('a', Shelves.MaxText + 1)],
            ["note 1", "incomplete\0text"],
            [folder, "relative"]
        ];
        foreach (string[] items in groups)
        {
            var file = items[0] == folder;
            var id = file ? Workspace.Files : Workspace.Text;
            var path = Path.Combine(folder, id + ".json");
            var original = JsonSerializer.SerializeToUtf8Bytes(items);
            File.WriteAllBytes(path, original);
            var disk = new StateStore(folder);
            var shelf = new Shelves(disk.Load(), disk);
            bool protectedList = false;
            try
            {
                if (file) shelf.AddFiles([Path.Combine(folder, "new")]);
                else shelf.PutText("edited", items[0]);
            }
            catch (InvalidDataException) { protectedList = true; }
            check(protectedList && disk.RecoveryNotices.Any(n => n.Contains(path)) &&
                File.ReadAllBytes(path).SequenceEqual(original) &&
                (file ? shelf.Paths : shelf.Texts).SequenceEqual(items.Take(items.Length - 1)),
                $"preserve partial list with {items.Length} records and explain where the original is");
            File.Delete(path);
        }
        File.WriteAllText(Path.Combine(folder, Workspace.Text + ".json"), """["same","same"]""");
        var normal = new StateStore(folder);
        var valid = new Shelves(normal.Load(), normal);
        valid.PutText("another");
        check(valid.Texts.SequenceEqual(["another", "same"]) && normal.RecoveryNotices.Count == 0,
            "ordinary deduplication is not a damaged list");
    }

    private static void StaleWriter(string folder, Action<bool, string> check)
    {
        static bool Refused(Action change)
        {
            try { change(); return false; }
            catch (IOException) { return true; }
        }

        var a = new StateStore(folder);
        var first = new Shelves(a.Load(), a);
        first.PutText("old");
        first.AddFiles([folder]);
        var b = new StateStore(folder);
        var snapshot = b.Load();
        var second = new Shelves(snapshot, b);
        first.PutText("new");
        bool conflict = Refused(() => second.RemoveText("old"));
        var reader = new StateStore(folder);
        check(new Shelves(reader.Load(), reader).Texts.Contains("new"),
            "stale writer removing an unrelated text must keep the earlier commit");
        check(conflict && second.Texts.SequenceEqual(["old"]), "conflicting write leaves the local snapshot intact");

        string added = Path.Combine(folder, "new");
        first.AddFiles([added]);
        check(Refused(() => second.RemoveFiles([folder])) && Refused(() => second.Clear(Workspace.Files))
            && new Shelves(reader.Load(), reader).Paths.SequenceEqual([added, folder]),
            "stale delete and clear preserve both stored paths");
        var other = b.Load();
        var updated = new Shelves(other, b);
        first.SetRestoration(Workspace.Text, false);
        check(Refused(() => updated.PutText("unexpected")) &&
              Refused(() => updated.SetRestoration(Workspace.Files, false)) &&
              !File.Exists(Path.Combine(folder, Workspace.Text + ".json")) &&
              reader.Load() is { RestoreText: false, RestoreFiles: true },
            "a stale preference cannot restart persistence or undo another session's privacy choice");
        check(Refused(() => b.Save(snapshot)), "reload on one store keeps earlier settings snapshots independent");

        var c = new StateStore(folder);
        var current = new Shelves(c.Load(), c);
        bool savedA = false, savedB = false;
        var left = Path.Combine(folder, "left");
        var right = Path.Combine(folder, "right");
        Parallel.Invoke(() => savedA = !Refused(() => first.AddFiles([left])),
                        () => savedB = !Refused(() => current.AddFiles([right])));
        check(savedA != savedB && new Shelves(reader.Load(), reader).Paths.SequenceEqual(
            [savedA ? left : right, added, folder]), "concurrent additions preserve the acknowledged commit");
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
