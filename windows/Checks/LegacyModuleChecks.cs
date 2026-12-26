using System.Text.Json;
using NotchBase.Core;

internal static class LegacyModuleChecks
{
    private const string Monitor = "dev.notchbase.system-monitor", Timer = "dev.notchbase.focus-timer",
        Links = "dev.notchbase.quick-access";
    public static void Run(Action<bool, string> check)
    {
        SparseLayouts(check);
        var canonical = JsonSerializer.Deserialize<Preferences>("""
            {"Pages":3,"Order":[{"Id":"focus-timer","Page":2},{"Id":"dev.notchbase.focus-timer","Page":1,"Enabled":false}],
             "FocusSeconds":680,"RestSeconds":66,"ExtensionData":{"dev.notchbase.focus-timer":{"FocusSeconds":"60"}}}
            """)!;
        var unique = ModuleFixtures.Open(canonical);
        check(unique.Modules.Count(m => m.Id == Timer) == 1 && unique.Find(Timer) is { Page: 1, Active: false } &&
            canonical.ExtensionData[Timer]["FocusSeconds"] == "60" && canonical.ExtensionData[Timer]["RestSeconds"] == "66",
            "partially migrated profiles preserve the completed slot and merge only missing fields");
        var lists = JsonSerializer.Deserialize<Preferences>("""
            {"ExtensionLists":{"org.example.counter":{"items":["first","second"],"bad":null,"mixed":["one",null]}},
             "SavedBundles":{"dev.notchbase.quick-access":{"Lists":{"Shortcuts":["saved"],"bad":[null],"missing":null}}}}
            """)!;
        ModuleFixtures.Open(lists);
        check(lists.ExtensionLists["org.example.counter"] is { Count: 1 } active && active["items"] is ["first", "second"] &&
            lists.SavedBundles[Links].Lists is { Count: 1 } kept && kept["Shortcuts"] is ["saved"],
            "invalid lists in both current and saved profiles leave neighboring lists and their order intact");
        RoundTrip(check);
    }

    private static void SparseLayouts(Action<bool, string> check)
    {
        static Workspace WithCounter(Preferences settings) =>
            ModuleFixtures.Open(settings, [new("org.example.counter", "个人计数器", "", "")]);

        var partial = JsonSerializer.Deserialize<Preferences>("""
            {"Pages":2,"Order":[{"Id":"focus-timer","Page":1}]}
            """)!;
        var partialWorkspace = ModuleFixtures.Open(partial);
        check(partialWorkspace.Active(Monitor) && partialWorkspace.Active(Links) &&
            partialWorkspace.Find(Timer) is { Active: true, Page: 1 },
            "old sparse settings retain the other default local cards");
        var personal = JsonSerializer.Deserialize<Preferences>("""
            {"Order":[{"Id":"org.example.counter"}],"IslandModules":["focus-timer","org.example.counter"]}
            """)!;
        var selected = WithCounter(personal);
        check(selected.IslandContent(ModuleFixtures.Priorities(false)) == (Timer, "org.example.counter"),
            "an old personal layout retains its pinned timer even if only the personal page was saved");
        var sparse = JsonSerializer.Deserialize<Preferences>("""
            {"Order":[{"Id":"org.example.counter"}],"RestSeconds":65,"ShowCores":false}
            """)!;
        var defaults = WithCounter(sparse);
        check(defaults.OnPage(0).Select(m => m.Id).SequenceEqual(["org.example.counter", Monitor, Timer, Links]) &&
            sparse.ExtensionData[Monitor]["ShowCores"] == "False" && sparse.ExtensionData[Timer]["RestSeconds"] == "65",
            "old profiles with only a few card options keep all three implicit defaults in their original order");
        var mixed = JsonSerializer.Deserialize<Preferences>("""
            {"Pages":2,"Order":[{"Id":"dev.notchbase.system-monitor","Removed":true,"Enabled":false,"Page":1}],
             "TimerSystemNotifications":true,"ShortcutFolders":false}
            """)!;
        var migrated = ModuleFixtures.Open(mixed);
        check(migrated.Find(Monitor) is { Enabled: false, Removed: true, Page: 1 } &&
            migrated.OnPage(0).Select(m => m.Id).SequenceEqual([Timer, Links]) &&
            mixed.SystemNotificationEnabled(Timer) && mixed.ExtensionData[Links]["ShortcutFolders"] == "False",
            "legacy switches restore missing defaults without reviving an explicitly removed canonical slot");
        var personalOnly = JsonSerializer.Deserialize<Preferences>("""
            {"Pages":3,"Order":[{"Id":"org.example.counter","Page":2,"Enabled":false}]}
            """)!;
        var restored = WithCounter(personalOnly);
        check(restored.Find("org.example.counter") is { Enabled: false, Page: 2 } &&
            restored.OnPage(0).Select(m => m.Id).SequenceEqual([Monitor, Timer, Links]),
            "a legacy layout with only a disabled personal card still includes the implicit local cards");
        var imported = JsonSerializer.Deserialize<Preferences>("""
            {"Pages":2,"Order":[{"Id":"dev.notchbase.focus-timer","Imported":true,"Enabled":false,"Page":1}]}
            """)!;
        var damaged = ModuleFixtures.Open(imported);
        check(damaged.Find(Timer) is { Enabled: false, Page: 1 } &&
            damaged.OnPage(0).Select(m => m.Id).SequenceEqual([Monitor, Links]),
            "an old imported namesake missing its approval stays disabled without suppressing unrelated local cards");
        var current = new Preferences
        {
            Order = [new() { Id = "org.example.counter" }], IslandModules = [Timer]
        };
        var reopened = JsonSerializer.Deserialize<Preferences>(JsonSerializer.Serialize(current))!;
        var modern = WithCounter(reopened);
        check(modern.OnPage(0).Select(m => m.Id).SequenceEqual(["org.example.counter"]) &&
            modern.Settings.IslandModules.SequenceEqual([Timer]),
            "a current personal layout retains its pinned choice without implicitly enabling absent bundles");
    }

    private static void RoundTrip(Action<bool, string> check)
    {
        var folder = Directory.CreateTempSubdirectory("nb-import-local-");
        try
        {
            var path = Path.Combine(folder.FullName, "settings.json");
            var store = new StateStore(folder.FullName);
            string first = Path.Combine(folder.FullName, new string('x', 5100), "旧资料 🌏.zip");
            string second = Path.Combine(folder.FullName, "常用", "readme.txt");
            var original = JsonSerializer.Serialize(new
            {
                Pages = 5, LastPage = 3, RememberPage = true,
                SampleSeconds = 5, ShowCores = false, FocusSeconds = 10021, RestSeconds = 61,
                TimerSystemNotifications = true, Terminal = "powershell",
                Shortcuts = new[] { first, second, first.ToUpperInvariant() },
                ShortcutCount = 8, ShortcutFolders = false, ShortcutActions = false,
                Order = new object[] {
                    new { Id = "quick-access", Page = 3 }, new { Id = "org.example.local", Page = 0 },
                    new { Id = "focus-timer", Page = 2, Enabled = false },
                    new { Id = "system-monitor", Page = 1, Enabled = false, Removed = true }
                },
                IslandModules = new[] { "focus-timer", Timer, "system-monitor" },
                MutedNoticeModules = new[] { "focus-timer", "org.example.local" },
                ExtensionData = new Dictionary<string, object> { ["org.example.local"] = new { Other = "kept" } }
            });
            File.WriteAllText(path, original);
            for (int run = 0; run < 2; run++)
            {
                var options = store.Load();
                check(options.Order.Select(item => item.Id).SequenceEqual([Links, "org.example.local", Timer, Monitor]) &&
                    options.Order[0] is { Active: true, Page: 3 } && options.Order[2] is { Enabled: false, Removed: false, Page: 2 } &&
                    options.Order[3] is { Removed: true, Page: 1 } && options.Pages == 5 && options.LastPage == 3 &&
                    options.RememberPage, "one stable ordered slot per legacy module, including disabled and removed slots");
                check(options.IslandModules.SequenceEqual([Timer, Monitor]) && !options.NoticeEnabled(Timer) &&
                    !options.NoticeEnabled("org.example.local") && options.SystemNotificationEnabled(Timer),
                    "canonical IDs deduplicate before the two indicator limit and preserve independent notice switches");
                var monitor = options.ExtensionData[Monitor];
                var timer = options.ExtensionData[Timer];
                var links = options.ExtensionData[Links];
                check(monitor["SampleSeconds"] == "5" && monitor["ShowCores"] == "False" &&
                    timer["FocusSeconds"] == "10021" && timer["RestSeconds"] == "61" &&
                    links["ShortcutCount"] == "8" && links["Terminal"] == "powershell" &&
                    links["ShortcutActions"] == "False" && links["ShortcutFolders"] == "False" &&
                    options.ExtensionLists[Links]["Shortcuts"].SequenceEqual([first, second]) &&
                    options.ExtensionData["org.example.local"]["Other"] == "kept",
                    "all previous fields and complete ordered path list survive the first write and restart");
                check(store.RecoveryNotices.Count == 0 && (run != 0 || File.ReadAllText(path) == original),
                    "migration requires neither an eager write nor a damaged-settings warning");
                store.Save(options);
            }
            var root = JsonSerializer.Deserialize<JsonElement>(File.ReadAllBytes(path));
            check(!root.TryGetProperty("Shortcuts", out _) && !root.TryGetProperty("FocusSeconds", out _) &&
                !root.TryGetProperty("SampleSeconds", out _), "saving stops writing duplicate legacy preferences");
        }
        finally { folder.Delete(true); }
    }
}
