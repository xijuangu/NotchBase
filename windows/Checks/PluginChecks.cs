using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using NotchBase.Core;

internal static class PluginChecks
{
    private const string Id = "org.example.counter";

    public static void Run(Action<bool, string> check)
    {
        check(PluginFile.CompactLabel(" 3/8 ") == "3/8" &&
            PluginFile.CompactLabel(new string('a', 24))?.Length == 24, "compact label trims and respects the limit");
        foreach (var invalid in new[] { null, " ", "a\nb", "\ufffd", "\u202e", "\ud800", "x\ue000", "\u034f", new string('a', 25) })
            check(PluginFile.CompactLabel(invalid) == null, "host and author preview reject invalid compact text");

        var legacyBytes = File.ReadAllBytes("Tests/Compatibility/Counter-222-Windows.notchplugin");
        var legacy = PluginFile.Parse(legacyBytes);
        ProfileRecovery(check, legacy);
        RestoreNamesakes(check, legacy);
        UnregisteredCopies(check, legacy, legacyBytes);
        Requirements(check, legacyBytes);
        var modern = JsonNode.Parse(legacyBytes)!.AsObject();
        modern["format"] = 2;
        modern["minimumHostVersion"] = "2.5.0";
        modern["capabilities"] = new JsonArray();
        var current = PluginFile.Parse(JsonSerializer.SerializeToUtf8Bytes(modern));
        check(current.Info.Id == Id && current.Info.Sha256 == legacy.Info.Sha256 &&
            current.Info.PackageHash != legacy.Info.PackageHash, "format 2 can require a host without adding entry points");
        modern["capabilities"] = new JsonArray("textDrop", "actions", "fileDrop");
        var declared = PluginFile.Parse(JsonSerializer.SerializeToUtf8Bytes(modern));
        var approval = new PluginReceipt(declared.Info, "Counter.notchplugin", "test-record");
        foreach (var damaged in new[]
        {
            declared.Info with { MinimumHostVersion = null }, declared.Info with { MinimumHostVersion = "2.5.00" },
            declared.Info with { Capabilities = (PluginCapabilities)8 }
        })
        {
            var preferences = new Preferences { Plugins = { [Id] = approval with { Info = damaged } } };
            check(!new Workspace(preferences).Settings.Plugins.ContainsKey(Id),
                "damaged requirements cannot authorize extra host entry points after restart");
        }
        var installed = approval with { Info = approval.Info with { Id = Workspace.Timer } };
        var collision = JsonSerializer.SerializeToElement(new
        {
            Pages = 4, FocusSeconds = 1210, RestSeconds = 29, TimerSystemNotifications = true,
            MutedNoticeModules = new[] { "focus-timer" },
            Order = new Placement[] { new() { Id = "focus-timer", Page = 2, Enabled = false },
                new() { Id = "org.example.other" }, new() { Id = Workspace.Timer, Page = 3, Imported = true } },
            Plugins = new Dictionary<string, PluginReceipt> { [Workspace.Timer] = installed },
            ExtensionData = new Dictionary<string, object> { [Workspace.Timer] = new { FocusSeconds = "7", Other = "own" } }
        }).Deserialize<Preferences>()!;
        var conflict = ModuleFixtures.Open(collision, [installed.Descriptor]);
        check(conflict.Find(Workspace.Timer) is { Imported: true, Page: 3, Active: true } &&
            conflict.Modules.Count(item => item.Id == Workspace.Timer) == 1 &&
            collision.Plugins[Workspace.Timer] == installed && collision.ExtensionData[Workspace.Timer].Count == 2 &&
            collision.ExtensionData[Workspace.Timer]["FocusSeconds"] == "7" &&
            collision.NoticeEnabled(Workspace.Timer) && !collision.SystemNotificationEnabled(Workspace.Timer),
            "a previously approved namesake receives no legacy settings or new permissions");
        var savedBundle = collision.SavedBundles[Workspace.Timer];
        check(savedBundle.Page == 2 && savedBundle.Index == 0 && savedBundle.Muted && savedBundle.SystemNotifications &&
            savedBundle.Values is { Count: 2 } && savedBundle.Values["FocusSeconds"] == "1210" &&
            savedBundle.Values["RestSeconds"] == "29", "preserve legacy data for a later explicit restore");
        var profile = Directory.CreateDirectory(Path.Combine(AppContext.BaseDirectory, $"nb-approved-{Guid.NewGuid():N}"));
        try
        {
            var disk = new StateStore(profile.FullName);
            RestoreLegacyOrder(check, profile, approval);
            new Workspace(disk.Load()).SavePlugin(Id, approval, declared, true, disk);
            var reopened = disk.Load().Plugins[Id];
            check(reopened == approval && disk.ReadPlugin(reopened.Info).Info == declared.Info &&
                reopened.Info.MinimumHostVersion == "2.5.0" &&
                reopened.Info.Capabilities == (PluginCapabilities.Actions | PluginCapabilities.FileDrop | PluginCapabilities.TextDrop),
                "a module with actions and drops keeps its complete approval across restarts");
            var bundled = new ModuleInfo(Id, "随附计数器", "随应用安装", "X");
            var upgrade = new Workspace(disk.Load(), [reopened.Descriptor], [bundled]);
            check(upgrade.Modules.Count(m => m.Id == Id) == 1 && upgrade.Find(Id) is { Imported: true, Active: true },
                "previously approved module remains the only copy after upgrading");
            upgrade.SavePlugin(Id, null, null, false, disk);
            check(upgrade.Info(Id) == bundled && upgrade.Find(Id) is { Removed: true, Imported: false },
                "removing an imported copy offers a separate explicit restore action");
            upgrade.Restore(Id);
            check(upgrade.Active(Id) && Rejects(() => upgrade.SavePlugin(Id, approval, declared, true, disk)),
                "installed bundled code stays protected against a same-id package");
            upgrade.Remove(Id);
            upgrade.Resize(3);
            upgrade.SavePlugin(Id, approval, declared, true, disk, page: 2);
            check(upgrade.Find(Id) is { Imported: true, Active: true, Page: 2 } && upgrade.Info(Id) == approval.Descriptor,
                "a separately reviewed package uses the chosen page when replacing a removed bundle");
            SourceSwitch(disk, upgrade, bundled, approval, declared, check);
            var orphaned = disk.Load();
            orphaned.Plugins.Remove(Id);
            var repaired = new Workspace(orphaned);
            repaired.SavePlugin(Id, approval, declared, true, disk, page: 0);
            check(repaired.Find(Id) is { Imported: true, Active: true, Page: 2 },
                "repair preserves a previous import's page even without standalone build fixtures");
            var fresh = new Workspace(new Preferences(), bundled: [bundled]);
            var old = new Workspace(ModuleFixtures.Open(new Preferences()).Settings, bundled: [bundled]);
            check(fresh.Active(Id) && old.Find(Id) is { Enabled: false, Removed: false },
                "fresh layouts show the card and existing layouts keep their visible modules");
        }
        finally { profile.Delete(true); }
        check(legacy.Icon == "\uE8EF", "the original v2.2.2 DLL declares a custom counter glyph");
        var receipt = new PluginReceipt(legacy.Info, "Counter.notchplugin", "test-record", Icon: legacy.Icon);
        var stored = JsonNode.Parse(JsonSerializer.SerializeToUtf8Bytes(receipt))!.AsObject();
        stored.Remove("Diagnostic");
        check(legacy.Info.MinimumHostVersion == null && legacy.Info.Capabilities == PluginCapabilities.None &&
            stored["Info"]!["MinimumHostVersion"] == null && stored["Info"]!["Capabilities"] == null,
            "legacy approvals keep their original shape and no new entry points");
        var reports = new JsonObject { [Id] = stored };
        PluginReceipt Restore() => new JsonObject { ["Plugins"] = reports.DeepClone() }
            .Deserialize<Preferences>()!.Plugins[Id];
        check(Restore() == receipt, "legacy approvals have no invented load history");
        stored["Diagnostic"] = "damaged";
        check(Restore() == receipt, "damaged diagnostics do not revoke approval");
        stored["Diagnostic"] = new JsonObject { ["LastGood"] = "C:\\private\\folder", ["Stage"] = 999, ["Recovery"] = -1 };
        check(Restore() == receipt, "non-version text and unknown states are discarded from diagnostics");
        var report = new PluginDiagnostic("1.0.0", PluginStage.View, PluginRecovery.Kept);
        stored["Diagnostic"] = JsonSerializer.SerializeToNode(report);
        check(Restore().Diagnostic == report, "the previous usable version and issue survive a restart");
        check(report.OnLoad("1.0.0") == report &&
            (report with { Recovery = PluginRecovery.Restored }).OnLoad("1.0.0").Stage == PluginStage.View,
            "loading a working fallback preserves the failed upgrade report");
        check(report.OnLoad("1.1.0") == new PluginDiagnostic("1.1.0") &&
            (report with { Recovery = PluginRecovery.Paused }).OnLoad("1.0.0") == new PluginDiagnostic("1.0.0"),
            "a working update or retry clears the failure");
        check(receipt.Descriptor.Icon == "\uE8EF" &&
            new PluginReceipt(legacy.Info, "Counter.notchplugin", "old-record").Descriptor.Icon == "\uE74C",
            "a confirmed module uses the author's glyph and older receipts have a fallback");
        foreach (string invalid in new[] { "", "\uE8EF\uE8EF", "\n", "\u200b", "\ud800" })
            check((receipt with { Icon = invalid }).Descriptor.Icon == "\uE74C", "an invalid glyph has a safe fallback");
        var source = Path.GetFullPath("build/windows/plugins/Counter-v1.notchplugin");
        var next = Path.GetFullPath("build/windows/plugins/Counter-v2.notchplugin");
        check(PluginFile.IsPluginPath(source) && PluginFile.IsPluginPath(Path.ChangeExtension(source, ".NotchPlugin"))
            && !PluginFile.IsPluginPath("relative.notchplugin") && !PluginFile.IsPluginPath(source + ".dll")
            && !PluginFile.IsPluginPath("//host/share/remote.notchplugin"), "native package paths");
        if (!File.Exists(source) || !File.Exists(next))
        {
            Console.WriteLine("Build both Counter examples to include native package fixtures.");
            return;
        }
        var bytes = File.ReadAllBytes(source);
        var first = PluginFile.Read(source);
        var update = PluginFile.Read(next);
        check(first.Info is { Id: Id, Title: "随手计数", Author: "NotchBase", Version: "1.0.0" } &&
            first.Info.PackageHash == Convert.ToHexStringLower(SHA256.HashData(bytes)) &&
            update.Info.Version == "1.1.0" && first.Info.PackageHash != update.Info.PackageHash,
            "independent author build has a unique whole-package fingerprint");
        var document = JsonNode.Parse(bytes)!.AsObject();
        string encoded = (string)document["payload"]!;
        byte[] dll = Convert.FromBase64String(encoded);
        check(first.Info.Sha256 == Convert.ToHexStringLower(SHA256.HashData(dll)),
            "payload and package have distinct digests");
        check(PluginFile.Parse(PluginFile.Pack(dll, string.Concat(Enumerable.Repeat("🌏", 60)), "0.0.0"))
            .Info.Version == "0.0.0" && PluginFile.Parse(PluginFile.Pack(dll, "A", "65535.65535.65535"))
            .Info.Version == "65535.65535.65535", "scalar author limits and version boundaries");
        var json = Encoding.UTF8.GetString(bytes);
        void Bad(byte[] invalid, string why) => check(Rejects(() => PluginFile.Parse(invalid)), why);
        void Replace(string name, JsonNode? replacement)
        {
            var changed = document.DeepClone().AsObject();
            changed[name] = replacement;
            Bad(JsonSerializer.SerializeToUtf8Bytes(changed), $"reject invalid {name}");
        }

        foreach (var name in document.Select(p => p.Key))
        {
            var copy = document.DeepClone().AsObject();
            copy.Remove(name);
            Bad(JsonSerializer.SerializeToUtf8Bytes(copy), "missing " + name);
        }
        Bad(Encoding.UTF8.GetBytes("{\"\\u0069d\":\"org.example.counter\"," + json[1..]), "escaped duplicate key");
        Bad(Encoding.UTF8.GetBytes("{\"files\":[]," + json[1..]), "extra files");
        Bad(Encoding.UTF8.GetBytes(json.Replace("\"format\":1", "\"format\":1.0", StringComparison.Ordinal)),
            "decimal format");
        Bad(new byte[PluginFile.MaxBytes + 1], "package limit");
        Replace("format", 2);
        Replace("id", "org.example.mismatch");
        Replace("id", "shared.org.example");
        Replace("id", "system-monitor");
        Replace("title", "另一个模块");
        Replace("author", null);
        Replace("author", "隐\u202e藏");
        Replace("author", new string('人', 61));
        Replace("summary", new string('字', 161));
        Replace("summary", "line\nbreak");
        Replace("platform", "macos-arm64");
        Replace("platform", "windows-arm64");
        Replace("sha256", first.Info.Sha256.ToUpperInvariant());
        Replace("sha256", new string('0', 64));
        Replace("payload", encoded + " ");
        Replace("payload", encoded[..30] + "\n" + encoded[30..]);
        Replace("payload", "...!");
        Replace("payload", new string('A', (PluginFile.MaxPayload / 3 + 2) * 4));
        foreach (var version in new[] { "v1.0.0", "1.2", "1.2.3.0", "01.2.3", "0.00.0", "1.2.65536", "1.2.-1", "1.０.0" })
            Replace("version", version);
        check(Rejects(() => PluginFile.Pack([0, 1, 2], "Example", "1.0.0")) &&
            Rejects(() => PluginFile.Pack(File.ReadAllBytes(typeof(Workspace).Assembly.Location), "Example", "1.0.0")),
            "a .NET library with no SDK entry point cannot become a module");
        var folder = Directory.CreateDirectory(Path.Combine(AppContext.BaseDirectory, $"nb-plugins-{Guid.NewGuid():N}"));
        try { Store(folder.FullName, check, bytes, update); }
        finally { folder.Delete(true); }
    }

    private static void SourceSwitch(StateStore disk, Workspace model, ModuleInfo bundle, PluginReceipt approval,
        PluginFile package, Action<bool, string> check)
    {
        model.SavePlugin(Id, null, null, false, disk);
        model.Restore(Id);
        model.Settings.Order.Add(new() { Id = "org.example.fixed" });
        model.Settings.ExtensionData[Id] = new() { ["value"] = "bundle" };
        model.Settings.ExtensionLists[Id] = new() { ["items"] = ["saved"] };
        model.Settings.SetNoticeEnabled(Id, false);
        model.Settings.SetSystemNotification(Id, true);
        model.Change(Id, null, disk);
        model.SavePlugin(Id, approval, package, true, disk, page: 2,
            stagedData: new() { ["value"] = "package" }, stagedLists: new() { ["items"] = ["imported"] });
        model.Settings.SetNoticeEnabled(Id, true);
        model.Settings.SetSystemNotification(Id, false);
        model.Assign(Id, 1);
        disk.Save(model.Settings);
        foreach (bool enabled in new[] { false, true })
        {
            // Simulate lost approval for a package that replaced an identically named bundled card.
            var folder = Path.Combine(disk.DirectoryPath, $"unapproved-{enabled}");
            Directory.CreateDirectory(folder);
            var copy = new StateStore(folder);
            var input = disk.Load();
            input.Plugins.Remove(Id);
            input.Order.Single(row => row.Id == Id).Enabled = enabled;
            File.WriteAllBytes(Path.Combine(folder, "settings.json"), JsonSerializer.SerializeToUtf8Bytes(input));
            var awaiting = new Workspace(copy.Load(), bundled: [bundle]);
            check(awaiting.CanImportBundle(Id) && !awaiting.Active(Id) &&
                awaiting.Settings.ExtensionData[Id]["value"] == "bundle",
                "missing approval leaves both sources off and offers a choice without mixing their settings");
            copy.Save(awaiting.Settings);
            var again = new Workspace(copy.Load(), bundled: [bundle]);
            check(again.RetainedImport(Id) == (1, enabled), "the recovery preview matches the imported slot");
            again.SavePlugin(Id, approval, package, enabled, copy);
            var repaired = new Workspace(copy.Load(), [approval.Descriptor], [bundle]);
            check(repaired.Find(Id) is { Page: 1, Imported: true } row && row.Active == enabled &&
                repaired.Settings.ExtensionData[Id]["value"] == "package" &&
                repaired.Settings.ExtensionLists[Id]["items"] is ["imported"] &&
                repaired.Settings.NoticeEnabled(Id) && !repaired.Settings.SystemNotificationEnabled(Id),
                "reapproval restores the separate package data, page and notice switches after another launch");
            repaired.SavePlugin(Id, null, null, false, copy);
            var original = copy.Load();
            check(original.ExtensionData[Id]["value"] == "bundle" && original.ExtensionLists[Id]["items"] is ["saved"] &&
                original.Order.Single(s => s.Id == Id).Page == 0 && original.SystemNotificationEnabled(Id) && !original.NoticeEnabled(Id),
                "explicit removal still recovers the original source after reapproval");
        }
        var stale = new Workspace(disk.Load(), [approval.Descriptor], [bundle]);
        model = new Workspace(disk.Load(), [approval.Descriptor], [bundle]);
        model.SavePlugin(Id, null, null, false, disk);
        var restored = disk.Load();
        check(restored.Order.First() is { Id: Id, Imported: false, Removed: true, Page: 0 } &&
            restored.ExtensionData[Id]["value"] == "bundle" && restored.ExtensionLists[Id]["items"] is ["saved"] &&
            restored.SystemNotificationEnabled(Id) && !restored.NoticeEnabled(Id) &&
            !restored.Plugins.ContainsKey(Id), "return to a removed bundle with its own original position and settings");
        bool failed = false;
        try { stale.SavePlugin(Id, null, null, false, disk); }
        catch (IOException) { failed = true; }
        check(failed && stale.Settings.Order.Last() is { Id: Id, Page: 1, Imported: true, Active: true } &&
            stale.Settings.ExtensionData[Id]["value"] == "package" &&
            stale.Settings.ExtensionLists[Id]["items"] is ["imported"] && stale.Settings.NoticeEnabled(Id) &&
            !stale.Settings.SystemNotificationEnabled(Id) && stale.Settings.Plugins[Id] == approval,
            "failed removal preserves the imported slot, approval, settings and notice switches");
        var damaged = stale.Settings;
        damaged.Plugins.Clear();
        var recovered = new Workspace(damaged, bundled: [bundle]);
        check(!recovered.Active(Id) && recovered.Settings.ExtensionData[Id]["value"] == "bundle" &&
            recovered.Settings.ExtensionLists[Id]["items"] is ["saved"],
            "lost approval cannot start either source or leak imported data into the recovered bundled profile");
        model.SavePlugin(Id, approval, package, true, disk, page: 2);
    }

    private static void UnregisteredCopies(Action<bool, string> check, PluginFile package, byte[] original)
    {
        var root = Directory.CreateDirectory(Path.GetFullPath($"build/checks/nb-unregistered-{Guid.NewGuid():N}"));
        try
        {
            var disk = new StateStore(root.FullName);
            var initial = disk.Load();
            var folder = root.CreateSubdirectory("Plugins").FullName;
            var file = Path.Combine(folder, package.Info.PackageHash + ".notchplugin");
            File.WriteAllBytes(file, original);
            File.WriteAllText(Path.Combine(folder, "unrelated.notchplugin"), "skip");
            File.WriteAllText(Path.Combine(folder, ".write.tmp"), "writing");
            if (!OperatingSystem.IsWindows())
                File.CreateSymbolicLink(Path.Combine(folder, new string('b', 64) + ".notchplugin"), file);
            var copy = disk.UnregisteredCopies(initial).Single();
            check(copy.Path == file && copy.Inspect() == package.Info && initial.Plugins.Count == 0 &&
                !File.Exists(Path.Combine(root.FullName, "settings.json")), "discover a local package without granting approval");
            var other = JsonNode.Parse(original)!;
            other["version"] = "1.2.0";
            File.WriteAllBytes(file, JsonSerializer.SerializeToUtf8Bytes(other));
            check(Rejects(() => copy.Inspect()), "reject a different valid package substituted under the old fingerprint");
            File.WriteAllBytes(file, original);
            var newer = PluginFile.Parse(JsonSerializer.SerializeToUtf8Bytes(other));
            var receipt = new PluginReceipt(package.Info, "Counter.notchplugin", "test");
            var workspace = ModuleFixtures.Open(initial);
            workspace.SavePlugin(Id, receipt, package, true, disk);
            check(!disk.UnregisteredCopies(disk.Load()).Any(), "an approved package leaves the recovery list");
            workspace.SavePlugin(Id, new(newer.Info, "Update.notchplugin", "test", receipt), newer, false, disk);
            check(!disk.UnregisteredCopies(disk.Load()).Any() && File.Exists(file), "skip the pending update and its rollback");
            workspace.SavePlugin(Id, null, null, false, disk);
            check(!disk.UnregisteredCopies(disk.Load()).Any() && !File.Exists(file), "removed copies are not proposed again");
            workspace.SavePlugin(Id, receipt, package, true, disk);
            // Windows denies deletion under a non-sharing handle. On Unix keep the original
            // aside and put a directory at the name so deletion also fails deterministically.
            if (!OperatingSystem.IsWindows())
            {
                File.Move(file, file + ".busy");
                Directory.CreateDirectory(file);
            }
            using (var taken = OperatingSystem.IsWindows()
                ? File.Open(file, FileMode.Open, FileAccess.Read, FileShare.None) : null)
                check(!workspace.SavePlugin(Id, null, null, false, disk), "busy removal revokes approval and reports deferred cleanup");
            if (!OperatingSystem.IsWindows())
            {
                Directory.Delete(file);
                File.Move(file + ".busy", file);
            }
            var reopened = disk.Load();
            check(!reopened.Plugins.ContainsKey(Id) && !disk.UnregisteredCopies(reopened).Any(),
                "an explicitly removed but still occupied copy stays out of recovery on restart");
            workspace = ModuleFixtures.Open(reopened);
            workspace.SavePlugin(Id, receipt, package, true, disk);
            var noApproval = disk.Load();
            noApproval.Plugins.Clear();
            check(disk.UnregisteredCopies(noApproval).Single().Hash == package.Info.PackageHash,
                "an explicit reinstall makes this copy recoverable again");
        }
        finally { root.Delete(true); }
    }

    private static void ProfileRecovery(Action<bool, string> check, PluginFile package)
    {
        var root = Directory.CreateDirectory(Path.GetFullPath($"build/checks/nb-profile-{Guid.NewGuid():N}"));
        try
        {
            // The first create succeeds, but another process has the committed file
            // open exclusively by the time we can verify it.
            var busy = root.CreateSubdirectory("readback").FullName;
            var locked = new StateStore(busy, path =>
            {
                using var lease = File.Open(path, FileMode.Open, FileAccess.Read, FileShare.None);
                return File.OpenRead(path);
            });
            var fresh = ModuleFixtures.Open(locked.Load());
            var expected = new PluginReceipt(package.Info, "Counter.notchplugin", "test");
            bool warned = false;
            try { fresh.SavePlugin(Id, expected, package, true, locked); }
            catch (ProfileConfirmationException e) { warned = e.Message.Contains("重新打开"); }
            check(warned && !fresh.Active(Id), "a busy readback asks to reopen without announcing success");
            var reopened = new StateStore(busy);
            check(reopened.Load().Plugins[Id] == expected && reopened.ReadPlugin(expected.Info).Info == package.Info,
                "an unconfirmed write preserves the approved copy for a clean restart");
            var path = Path.Combine(root.FullName, "settings.json");
            var backup = Path.Combine(root.FullName, "settings.recovered.json");
            var store = new StateStore(root.FullName);
            var workspace = ModuleFixtures.Open(store.Load());
            workspace.Resize(2);
            var receipt = new PluginReceipt(package.Info, "Counter.notchplugin", "test");
            store.Save(workspace.Settings);
            var layout = File.ReadAllBytes(path);
            using (File.Open(Path.Combine(root.FullName, "profile.lock"), FileMode.Open, FileAccess.ReadWrite, FileShare.None))
            {
                bool retry = false;
                try { workspace.SavePlugin(Id, receipt, package, true, store, page: 1); }
                catch (IOException error) { retry = error.Message.Contains("重试"); }
                check(retry && !workspace.Active(Id) && !workspace.Settings.Plugins.Any() &&
                    File.ReadAllBytes(path).SequenceEqual(layout), "a busy profile explains how to retry without claiming installation");
            }
            if (!OperatingSystem.IsWindows())
            {
                var moved = Path.Combine(root.FullName, "moved.json");
                File.Move(path, moved);
                File.CreateSymbolicLink(path, moved);
                bool blocked = false;
                try { workspace.SavePlugin(Id, receipt, package, true, store, page: 1); }
                catch (IOException error) { blocked = error.Message.Contains("链接"); }
                check(blocked && !workspace.Active(Id) && File.ResolveLinkTarget(path, false) != null &&
                    File.ReadAllBytes(moved).SequenceEqual(layout), "avoid split writes when a profile has been redirected");
                File.Delete(path);
                File.Move(moved, path);
            }
            workspace.SavePlugin(Id, receipt, package, true, store, page: 1,
                stagedData: new() { ["elapsed"] = "16" }, stagedLists: new() { ["items"] = ["A", "B"] });
            var original = JsonNode.Parse(File.ReadAllBytes(path))!;
            foreach (var section in new[] { "ExtensionData", "ExtensionLists", "Plugins", "SavedBundles", "Cards" })
            foreach (var damaged in new[] { """ "org.example.damaged":[{"unreadable":21}] """, """ "\uD800":{} """ })
            {
                var copy = original.DeepClone();
                copy[section]!["org.example.damaged"] = false;
                var input = Encoding.UTF8.GetBytes(copy.ToJsonString().Replace("\"org.example.damaged\":false", damaged));
                File.WriteAllBytes(path, input);
                var disk = new StateStore(root.FullName);
                var settings = disk.Load();
                check(settings.Pages == 2 && settings.Plugins.Count == 1 && settings.Plugins[Id] == receipt &&
                    settings.ExtensionData[Id]["elapsed"] == "16" && settings.ExtensionLists[Id]["items"] is ["A", "B"] &&
                    settings.Order.Any(slot => slot.Id == Id && slot.Page == 1),
                    $"a malformed {section} entry leaves the other modules, layout and approvals intact");
                check(disk.RecoveryNotices.Count == 1 && File.ReadAllBytes(backup).SequenceEqual(input),
                    $"record recovery preserves the original {section} before the next write");
                disk.Save(settings);
                check(new StateStore(root.FullName).Load().Plugins[Id] == receipt, "repaired profile reopens");
            }
        }
        finally { root.Delete(true); }
    }

    private static void RestoreNamesakes(Action<bool, string> check, PluginFile first)
    {
        var second = PluginFile.Parse(File.ReadAllBytes("Tests/Compatibility/Transfer-260-Windows.notchplugin"));
        var anchor = new ModuleInfo("org.example.middle", "Middle", "", "");
        var packages = new[] { first, second };
        var originals = packages.Select(p => new ModuleInfo(p.Info.Id, p.Info.Title, "", "")).Append(anchor).ToArray();
        foreach (var ids in new[] { new[] { first.Info.Id, second.Info.Id, anchor.Id }, new[] { second.Info.Id, anchor.Id, first.Info.Id } })
        foreach (var order in new[] { packages, packages.Reverse().ToArray() })
        {
            var root = Directory.CreateTempSubdirectory("nb-positions-");
            try
            {
                var store = new StateStore(root.FullName);
                var settings = new Preferences
                {
                    Order = ids.Select(id => new Placement { Id = id, Imported = id != anchor.Id }).ToList(),
                    SavedBundles = new() { [first.Info.Id] = new(0, 0, null, null, false, false),
                        [second.Info.Id] = new(0, 1, null, null, false, false) }
                };
                var current = new Workspace(settings, bundled: originals);
                foreach (var package in order)
                {
                    current.SavePlugin(package.Info.Id, new(package.Info, "Demo.notchplugin", "test"), package, true, store);
                    var saved = store.Load();
                    current = new Workspace(saved, saved.Plugins.Values.Select(p => p.Descriptor), originals);
                }
                check(current.Modules.Select(m => m.Id).SequenceEqual(ids),
                    "reapproving two namesakes in either order keeps their original positions");
                foreach (var package in order) current.SavePlugin(package.Info.Id, null, null, false, store);
                check(current.Modules.Select(m => m.Id).SequenceEqual(originals.Select(b => b.Id)),
                    "switching back restores each original bundled position");
            }
            finally { root.Delete(true); }
        }
    }

    private static void RestoreLegacyOrder(Action<bool, string> check, DirectoryInfo root, PluginReceipt receipt)
    {
        // In 2.9 a user can put the independent version before the original.
        // Switch sources in both orders, reopening the saved layout each time.
        string[] original = ["system-monitor", "focus-timer", "quick-access"];
        string[] cases = [Workspace.Timer, Workspace.Links, Workspace.Monitor];
        foreach (string[] imported in new[] { cases[..1], cases[..2], cases[..2].Reverse().ToArray(), cases })
        {
            var disk = new StateStore(root.CreateSubdirectory(Guid.NewGuid().ToString("N")).FullName);
            var profile = new Preferences();
            foreach (string id in imported.Order())
            {
                profile.Order.Add(new() { Id = id, Imported = true });
                profile.Plugins.Add(id, receipt with { Info = receipt.Info with { Id = id } });
            }
            foreach (string id in original) profile.Order.Add(new() { Id = id });
            disk.Save(profile);
            foreach (string id in imported)
            {
                var current = disk.Load();
                var workspace = ModuleFixtures.Open(current, current.Plugins.Values.Select(p => p.Descriptor));
                workspace.SavePlugin(id, null, null, false, disk);
                workspace.Restore(id);
                disk.Save(workspace.Settings);
            }
            check(disk.Load().Order.Select(p => p.Id).SequenceEqual([Workspace.Monitor, Workspace.Timer, Workspace.Links]),
                "restoring a bundle excludes earlier independent copies from its saved position");
        }
    }

    private static void Requirements(Action<bool, string> check, byte[] legacy)
    {
        var cases = JsonNode.Parse(File.ReadAllBytes("Tests/Contracts/plugin-requirements.json"))!.AsArray();
        foreach (var item in cases)
        {
            var package = JsonNode.Parse(legacy)!.AsObject();
            foreach (var (name, value) in item!["fields"]!.AsObject()) package[name] = value?.DeepClone();
            string result;
            try
            {
                _ = PluginFile.Parse(JsonSerializer.SerializeToUtf8Bytes(package));
                result = "accept";
            }
            catch (InvalidDataException error)
            {
                result = error.Message.Contains("更新 NotchBase") ? "upgrade" : "reject";
                if (result == "upgrade")
                    check(error.Message.Contains((string)package["minimumHostVersion"]!) &&
                        error.Message.Contains(PluginFile.CurrentHostVersion), "upgrade identifies both required and installed host versions");
                if ((string?)item["errorField"] is { } field)
                    check(error.Message.Contains(field), $"{item["name"]} should name {field}: {error.Message}");
            }
            check(result == (string)item["result"]!, $"native module contract {item["name"]}: {result}");
        }
    }

    private static bool Rejects(Action action)
    {
        try { action(); return false; }
        catch (InvalidDataException) { return true; }
    }

    private static void Store(string folder, Action<bool, string> check, byte[] bytes, PluginFile update)
    {
        var snapshot = PluginFile.Parse(bytes);
        var expected = bytes.ToArray();
        Array.Clear(bytes);
        var first = new PluginReceipt(snapshot.Info, "Counter.notchplugin", "test-record");
        var next = new PluginReceipt(update.Info, "Counter-v2.notchplugin", "test-record");
        var disk = new StateStore(folder);
        var workspace = new Workspace(disk.Load());
        workspace.Resize(4);
        workspace.SavePlugin(Id, first, snapshot, true, disk, page: 3, stagedData: new() { ["count"] = "7" });
        string Copy(PluginReceipt receipt) => Path.Combine(folder, "Plugins", receipt.Info.PackageHash + ".notchplugin");
        check(File.ReadAllBytes(Copy(first)).AsSpan().SequenceEqual(expected) && disk.ReadPlugin(first.Info).Info == snapshot.Info &&
            disk.Load().Order.Single(p => p.Id == Id).Page == 3, "only immutable preview bytes and the chosen page are committed");
        var stale = new Workspace(disk.Load(), [first.Descriptor]);
        workspace.SavePlugin(Id, first, null, false, disk);
        bool failed = false;
        try { stale.SavePlugin(Id, next, update, true, disk, stagedData: new() { ["count"] = "9" }); }
        catch (IOException) { failed = true; }
        check(failed && stale.Settings.Plugins[Id] == first && stale.Settings.ExtensionData[Id]["count"] == "7" &&
            !File.Exists(Copy(next)) && disk.ReadPlugin(first.Info).Info == first.Info,
            "stale update rolls back metadata, storage and staged settings");
        var pending = next with { Previous = first };
        workspace.SavePlugin(Id, pending, update, false, disk);
        var restarted = disk.Load();
        check(restarted.Plugins[Id].Previous == first && File.Exists(Copy(first)) && File.Exists(Copy(next))
            && restarted.Order.Single(p => p.Id == Id) is { Page: 3, Enabled: false },
            "disabled updates retain one last working version");
        var restored = new Workspace(restarted, [pending.Descriptor]);
        restored.SavePlugin(Id, first, null, false, disk);
        check(!File.Exists(Copy(next)) && disk.Load().Plugins[Id] == first && File.Exists(Copy(first)),
            "falling back revokes the failed update and survives relaunch");
        File.WriteAllText(Copy(first), "damaged");
        check(Rejects(() => disk.ReadPlugin(first.Info)), "read refuses changed bytes");
        restored.SavePlugin(Id, first, snapshot, true, disk);
        check(disk.ReadPlugin(first.Info).Info == first.Info, "reimport repairs a corrupted copy");
        restored.SavePlugin(Id, next, update, true, disk, page: 0);
        check(new Workspace(disk.Load(), [next.Descriptor]).Find(Id) is { Page: 3, Active: true } &&
            !File.Exists(Copy(first)) && disk.ReadPlugin(next.Info).Info == next.Info,
            "a successful update retains the assigned page and removes the old copy");
        string settingsPath = Path.Combine(folder, "settings.json");
        var damaged = JsonNode.Parse(File.ReadAllBytes(settingsPath))!;
        damaged["Plugins"]![Id] = "damaged";
        File.WriteAllBytes(settingsPath, JsonSerializer.SerializeToUtf8Bytes(damaged));
        restored = new Workspace(disk.Load());
        check(restored.Find(Id) == null && restored.Settings.Pages == 4, "lost approval cannot start a module");
        restored.SavePlugin(Id, next, update, true, disk);
        check(restored.Find(Id) is { Page: 3, Active: true } && disk.Load().ExtensionData[Id]["count"] == "7",
            "approved repair restores an orphaned import's placement and settings");
        var invalidName = Path.Combine(folder, "bad\u202ename.notchplugin");
        check(Rejects(() => PluginFile.Read(invalidName)), "reject an unsafe display name before opening it");
        restored.SavePlugin(Id, null, null, false, disk);
        var removed = disk.Load();
        check(!removed.Plugins.ContainsKey(Id) && !removed.ExtensionData.ContainsKey(Id) &&
            removed.Order.All(m => m.Id != Id) && !File.Exists(Copy(next)), "remove installation, trust and module settings");
        var card = CardFile.Read(Path.GetFullPath("Examples/SharedCards/WorldClock.notchmodule"));
        restored.Install(restored.Preview(card), disk, page: 2);
        restored.Install(restored.Preview(card with { Version = 2 }), disk, page: 0);
        check(disk.Load().Order.Single(p => p.Id == card.ModuleId).Page == 2,
            "shared card first install chooses page, updates retain page");
        if (!OperatingSystem.IsWindows())
        {
            var folderName = Path.Combine(folder, "Plugins");
            Directory.Delete(folderName);
            var target = Directory.CreateDirectory(Path.Combine(folder, "other"));
            Directory.CreateSymbolicLink(folderName, target.FullName);
            failed = false;
            try { restored.SavePlugin(Id, first, snapshot, true, disk); }
            catch (IOException) { failed = true; }
            check(failed && !target.EnumerateFileSystemInfos().Any() && restored.Find(Id) == null,
                "a linked plugin directory cannot redirect an install");
            Directory.Delete(folderName);
        }
    }
}
