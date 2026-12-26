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
            IslandPreferences(sandbox.CreateSubdirectory("island").FullName, check);
            Migration(sandbox.CreateSubdirectory("upgrade").FullName, check, clock);
            Settings(sandbox.CreateSubdirectory("configuration").FullName, check, clock);
            StaleWriter(sandbox.CreateSubdirectory("writers").FullName, check);
            TemporaryCopies(sandbox.CreateSubdirectory("staging").FullName, check);
        }
        finally { sandbox.Delete(true); }
    }

    private static void IslandPreferences(string folder, Action<bool, string> check)
    {
        var store = new StateStore(folder);
        var fresh = store.Load();
        check(fresh is { Island: true, Hover: false, IslandOpacity: 70, OpenDelay: 400, CloseDelay: 250 }, "fresh compact preferences");
        check(fresh is { ClickThrough: true, PointerOpacity: 15, EdgeWake: EdgeWake.Dwell },
            "a new island passes the pointer through and waits at the edge");
        store.Save(fresh);
        check(store.Load() is { Island: true, Hover: false, IslandOpacity: 70, CloseDelay: 250, ClickThrough: true, EdgeWake: EdgeWake.Dwell }, "new defaults survive restart");

        var path = Path.Combine(folder, "settings.json");
        check(fresh.PanelShortcut == null, "new users keep every system shortcut");
        fresh.PanelShortcut = new PanelShortcut(3, 32);
        store.Save(fresh);
        check(store.Load().PanelShortcut?.Label == "Ctrl + Alt + Space", "a custom panel toggle survives restart");
        foreach (var invalid in new[] { new PanelShortcut(0, 'A'), new PanelShortcut(4, 'B'),
                    new PanelShortcut(8, 'L'), new PanelShortcut(3, 0x7b), new PanelShortcut(-1, 0) })
        {
            fresh.PanelShortcut = invalid;
            store.Save(fresh);
            check(store.Load() is { PanelShortcut: null, ClickThrough: true }, "unusable combinations release only the hotkey");
        }
        foreach (var broken in new[] { """ "PanelShortcut":{"Modifiers":6,"VirtualKey":"bad"} """,
                     """ "EdgeWake":"typo" """, """ "ClickThrough":[] """, """ "PointerOpacity":{} """ })
        {
            File.WriteAllText(path, "{\"Pages\":4,\"Island\":true,\"Hover\":false,\"IslandModules\":[\"focus-timer\"]," + broken + "}");
            check(store.Load() is { Pages: 4, IslandModules: [Workspace.Timer], PanelShortcut: null, EdgeWake: EdgeWake.Off },
                "invalid interaction value stays local to that setting");
        }
        foreach (var mode in Enum.GetValues<EdgeWake>())
        {
            var choice = store.Load();
            choice.EdgeWake = mode;
            choice.ClickThrough = false;
            choice.Island = false;
            choice.PointerOpacity = 0;
            store.Save(choice);
            var restored = store.Load();
            check(restored.EdgeWake == mode && !restored.Island && !restored.ClickThrough && restored.PointerOpacity == 0,
                $"hidden island keeps independent {mode} and pointer preferences");
        }
        File.WriteAllText(path, """{"Island":true,"IslandOpacity":30,"PointerOpacity":95,"EdgeWake":9,"Pages":4}""");
        check(store.Load() is { PointerOpacity: 30, EdgeWake: EdgeWake.Off, Pages: 4 }, "limit pointer opacity and reject unknown modes locally");
        File.WriteAllText(path, """{"Island":true,"Hover":false,"OpenDelay":180,"IslandModules":["focus-timer"],"Pages":3}""");
        var click = store.Load();
        check(click is { Island: true, ClickThrough: false, Hover: false, EdgeWake: EdgeWake.Off, OpenDelay: 180, Pages: 3,
            IslandModules: [Workspace.Timer] }, "upgrading the 2.5.0 default preserves click navigation, layout and delay");
        store.Save(click);
        check(store.Load() is { ClickThrough: false, EdgeWake: EdgeWake.Off }, "click navigation survives a second launch");
        File.WriteAllText(path, """{"Schema":1,"Island":false,"Hover":false,"IslandOpacity":45,"CloseDelay":750}""");
        check(store.Load() is { Island: false, Hover: false, EdgeWake: EdgeWake.Off, IslandOpacity: 45, CloseDelay: 750 }, "existing tray-only profile");
        File.WriteAllText(path, """{"Island":true,"Hover":true,"IslandOpacity":90,"CloseDelay":100}""");
        check(store.Load() is { Island: true, Hover: true, ClickThrough: false, EdgeWake: EdgeWake.Off, IslandOpacity: 90, CloseDelay: 100 }, "existing hover profile");
        File.WriteAllText(path, """{"Schema":1,"Pages":2}""");
        check(store.Load() is { Island: false, Hover: true, EdgeWake: EdgeWake.Dwell, OpenDelay: 180, IslandOpacity: 80, CloseDelay: 500 },
            "older files keep the previous behavior for missing fields");
    }

    private static void Migration(string folder, Action<bool, string> check, SharedCard clock)
    {
        const string oldLayout = """
            {"Schema":1,"Pages":2,"RestoreFiles":true,"RestoreText":false,"FocusSeconds":1250,
             "Order":[{"Id":"system-monitor"},{"Id":"file-shelf"},{"Id":"text-shelf"},
                      {"Id":"focus-timer","Page":1},{"Id":"quick-access","Page":1}]}
            """;
        var config = Path.Combine(folder, "settings.json");
        File.WriteAllText(config, oldLayout);
        var disk = new StateStore(folder);
        var files = Path.Combine(folder, "file-shelf.json");
        var text = Path.Combine(folder, "text-shelf.json");
        File.WriteAllText(files, """["C:\\项目\\资料"]""");
        File.WriteAllText(text, """["draft","unfinished""");
        var original = new[] { files, text }.ToDictionary(f => f, File.ReadAllBytes);
        using (File.Open(text, FileMode.Open, FileAccess.ReadWrite, FileShare.None))
        {
            var model = ModuleFixtures.Open(disk.Load());
            check(model.Settings.Pages == 1 && model.OnPage(0).Select(m => m.Id).SequenceEqual(
                [Workspace.Monitor, Workspace.Timer, Workspace.Links]) && model.Settings.ExtensionData[Workspace.Timer]["FocusSeconds"] == "1250" && model.Settings.IslandOpacity == 80,
                "only the old default layout folds into one page");
            check(File.ReadAllText(config) == oldLayout && disk.RecoveryNotices.Count == 0,
                "a normal upgrade does not edit or report damaged settings on load");
            disk.Save(model.Settings);
        }
        check(!File.ReadAllText(config).Contains("shelf") && !File.ReadAllText(config).Contains("RestoreText")
            && ModuleFixtures.Open(disk.Load()).Settings.Pages == 1, "saving the upgraded three-module layout is stable");
        foreach (var id in new[] { "text-shelf", "file-shelf" })
        {
            bool rejected = false;
            try { _ = ModuleFixtures.Open(disk.Load(), [new ModuleInfo(id, "Example", "", "")]); }
            catch (InvalidDataException) { rejected = true; }
            check(rejected, "retired identifiers cannot be claimed by personal modules");
        }
        foreach (var changed in new Action<Preferences>[] {
            p => p.Order[2].Page = 1, p => p.Order[1].Removed = true,
            p => p.Order[3].Enabled = false, p => p.Order.Reverse(),
            p => p.RememberPage = true, p => p.Order.Add(new() { Id = "org.example.more" }),
            p => p.IslandModules = ["focus-timer", "quick-access"],
            p => p.ExtensionLists[Workspace.Links] = new() { ["Shortcuts"] = ["example"] }
        })
        {
            var settings = JsonSerializer.Deserialize<Preferences>(oldLayout)!;
            changed(settings);
            var model = ModuleFixtures.Open(settings);
            check(model.Settings.Pages == 2 && model.Find(Workspace.Timer)?.Page == 1 &&
                model.Find(Workspace.Links)?.Page == 1, "a custom two-page layout preserves assigned pages");
        }

        const string local = "org.example.local";
        var custom = JsonSerializer.Deserialize<Preferences>(oldLayout)!;
        custom.Pages = 4;
        custom.RememberPage = true;
        custom.LastPage = 3;
        custom.Order[1].Removed = true;
        custom.Order[4].Page = 3;
        custom.Order[3].Enabled = false;
        custom.Order.Add(new() { Id = local, Page = 2 });
        custom.ExtensionData[local] = new() { ["value"] = "saved" };
        custom.Order.Add(new() { Id = clock.ModuleId, Page = 1 });
        custom.Cards[clock.ModuleId] = Encoding.UTF8.GetString(CardFile.Encode(clock));
        File.WriteAllBytes(config, JsonSerializer.SerializeToUtf8Bytes(custom));
        var upgraded = ModuleFixtures.Open(disk.Load(), [new ModuleInfo(local, "Local", "", "")]);
        check(upgraded.Settings is { Pages: 4, RememberPage: true, LastPage: 3 }
            && upgraded.Find(local)?.Page == 2 && upgraded.Settings.ExtensionData[local]["value"] == "saved"
            && upgraded.Find(clock.ModuleId)?.Page == 1 && upgraded.Find(Workspace.Links)?.Page == 3
            && upgraded.Find(Workspace.Timer) is { Enabled: false, Page: 1 }
            && upgraded.Modules.Count == 5, "retain custom pages, switches, extension settings and shared cards");
        upgraded.Change(Workspace.Monitor, null, disk);
        upgraded.Change(Workspace.Monitor, true, disk);
        File.WriteAllText(config, "{");
        var repaired = ModuleFixtures.Open(disk.Load());
        disk.Save(repaired.Settings);
        check(original.All(f => f.Value.SequenceEqual(File.ReadAllBytes(f.Key))) &&
            Directory.GetFiles(folder, "*-shelf*").Length == 2,
            "upgrade, removal and settings recovery leave old files and text untouched");
    }

    private static void TemporaryCopies(string folder, Action<bool, string> check)
    {
        string Stage(string name)
        {
            var path = Path.Combine(folder, $"{name}.json.{Guid.NewGuid():N}.tmp");
            File.WriteAllText(path, "private transaction");
            return path;
        }
        var saved = Stage("text-shelf");
        var paths = Stage("file-shelf");
        var config = Stage("settings");
        var unrelated = Stage("some-other-file");
        var invalid = Path.Combine(folder, "settings.json." + new string('x', 32) + ".tmp");
        File.WriteAllText(invalid, "unrelated");
        var directory = Directory.CreateDirectory(Path.Combine(folder, $"settings.json.{Guid.NewGuid():N}.tmp"));
        string? link = null;
        if (!OperatingSystem.IsWindows())
        {
            link = Path.Combine(folder, $"settings.json.{Guid.NewGuid():N}.tmp");
            File.CreateSymbolicLink(link, unrelated);
        }
        new StateStore(folder).Load();
        check(File.Exists(saved) && File.Exists(paths) && !File.Exists(config),
            "only abandoned settings transactions may be cleaned on startup");
        check(File.Exists(unrelated) && File.Exists(invalid) && Directory.Exists(directory.FullName) &&
            (link == null || File.Exists(link)), "leave similar names, directories and links untouched");
        config = Stage("settings");
        using (File.Open(Path.Combine(folder, "profile.lock"), FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.None))
        {
            var reader = new StateStore(folder);
            reader.Load();
            check(File.Exists(config) && reader.RecoveryNotices.Count > 0, "busy profile keeps live transactions");
        }
        using (File.Open(config, FileMode.Open, FileAccess.ReadWrite, FileShare.None))
        {
            var reader = new StateStore(folder);
            reader.Load();
            check(File.Exists(config) && reader.RecoveryNotices.Count > 0, "an older active writer keeps its transaction");
        }
        new StateStore(folder).Load();
        check(!File.Exists(config), "an interrupted writer is cleaned up once the profile becomes available");
    }

    private static void StaleWriter(string folder, Action<bool, string> check)
    {
        static bool Refused(Action change)
        {
            try { change(); return false; }
            catch (IOException) { return true; }
        }

        var disk = new StateStore(folder);
        var first = ModuleFixtures.Open(disk.Load());
        var stale = ModuleFixtures.Open(disk.Load());
        first.Change(Workspace.Timer, false, disk);
        check(Refused(() => stale.Change(Workspace.Links, null, disk)) && stale.Active(Workspace.Links) &&
              !ModuleFixtures.Open(disk.Load()).Active(Workspace.Timer), "stale changes keep the committed settings and roll back locally");
        var second = new StateStore(folder);
        var left = disk.Load();
        var right = second.Load();
        left.ExtensionData[Workspace.Timer] = new() { ["FocusSeconds"] = "3600" };
        right.ExtensionData[Workspace.Timer] = new() { ["FocusSeconds"] = "7200" };
        bool savedA = false, savedB = false;
        Parallel.Invoke(() => savedA = !Refused(() => disk.Save(left)),
                        () => savedB = !Refused(() => second.Save(right)));
        check(savedA != savedB && disk.Load().ExtensionData[Workspace.Timer]["FocusSeconds"] == (savedA ? "3600" : "7200"),
            "concurrent saves preserve the acknowledged commit");
        check(Refused(() => disk.Save(first.Settings)), "older snapshots stay independent after another load");
    }

    private static void Settings(string folder, Action<bool, string> check, SharedCard clock)
    {
        var disk = new StateStore(folder);
        var path = Path.Combine(folder, "settings.json");
        var backup = Path.Combine(folder, "settings.recovered.json");
        foreach (var (raw, expected) in new[] { (-1, 20), (20, 20), (67, 67), (100, 100), (125, 100) })
        {
            var value = disk.Load();
            value.IslandOpacity = raw;
            disk.Save(value);
            check(disk.Load().IslandOpacity == expected, $"saved compact opacity {raw} clamps to {expected}");
        }
        var damaged = new Preferences
        {
            Pages = 2,
            Order = [null!, new() { Id = Workspace.Timer, Page = 1 }, new() { Id = Workspace.Timer },
                new() { Id = "shared.broken", Enabled = false }, new() { Id = "org.private.tool", Page = 1 }],
            Cards = new() { [clock.ModuleId] = Encoding.UTF8.GetString(CardFile.Encode(clock)),
                ["shared.broken"] = "{", ["shared.empty"] = null! },
            ExtensionData = new() { ["test.empty"] = null!, ["test.card"] = new() { ["keep"] = "ok", ["bad"] = null! } }
        };
        var legacy = JsonSerializer.SerializeToNode(damaged)!;
        legacy["Shortcuts"] = new System.Text.Json.Nodes.JsonArray(null, folder, "relative");
        File.WriteAllBytes(path, JsonSerializer.SerializeToUtf8Bytes(legacy));
        var original = File.ReadAllBytes(path);
        var prefs = disk.Load();
        var model = ModuleFixtures.Open(prefs);
        check(prefs.ExtensionLists[Workspace.Links]["Shortcuts"].SequenceEqual([folder]) && model.Find(Workspace.Timer)?.Page == 1, "keep usable settings");
        check(model.Cards.Count == 1 && model.Cards.ContainsKey(clock.ModuleId), "isolate a damaged shared card");
        check(prefs.Order.All(item => item.Id != "shared.broken") && prefs.Order.Any(item => item.Id == "org.private.tool"),
            "clear obsolete shared placements while keeping personal modules");
        check(prefs.ExtensionData.Count == 1 && prefs.ExtensionData["test.card"].Single().Value == "ok", "recover extension values");
        disk.Save(prefs);
        check(disk.RecoveryNotices.Count == 1 && original.SequenceEqual(File.ReadAllBytes(backup)), "preserve exact original settings");
        File.WriteAllText(path, "{");
        check(new StateStore(folder).Load().Pages == 1 && File.ReadAllText(backup) == "{", "unreadable settings get one backup");
        File.WriteAllText(path, """{"Schema":42}""");
        bool refused = false;
        try { disk.Load(); }
        catch (InvalidDataException) { refused = true; }
        check(refused && File.ReadAllText(backup) == "{" && File.ReadAllText(path).Contains("42"), "preserve future schemas");
    }
}
