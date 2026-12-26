using System.Text.Json;
using NotchBase.Core;

internal static class LegacyModuleChecks
{
    private const string Monitor = "dev.notchbase.system-monitor", Timer = "dev.notchbase.focus-timer",
        Links = "dev.notchbase.quick-access";
    public static void Run(Action<bool, string> check)
    {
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
        var selected = ModuleFixtures.Open(personal, [new("org.example.counter", "个人计数器", "", "")]);
        check(selected.IslandContent(ModuleFixtures.Priorities(false)) == (Timer, "org.example.counter"),
            "an old personal layout retains its pinned timer even if only the personal page was saved");
        var canonical = JsonSerializer.Deserialize<Preferences>("""
            {"Pages":3,"Order":[{"Id":"focus-timer","Page":2},{"Id":"dev.notchbase.focus-timer","Page":1,"Enabled":false}],
             "FocusSeconds":680,"RestSeconds":66,"ExtensionData":{"dev.notchbase.focus-timer":{"FocusSeconds":"60"}}}
            """)!;
        var unique = ModuleFixtures.Open(canonical);
        check(unique.Modules.Count(m => m.Id == Timer) == 1 && unique.Find(Timer) is { Page: 1, Active: false } &&
            canonical.ExtensionData[Timer]["FocusSeconds"] == "60" && canonical.ExtensionData[Timer]["RestSeconds"] == "66",
            "partially migrated profiles preserve the completed slot and merge only missing fields");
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
