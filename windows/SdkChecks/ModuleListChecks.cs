using System.IO;
using Fixtures;
using NotchBase.Core;
using NotchBase.Desktop;
using NotchBase.SDK;

internal static class ModuleListChecks
{
    public static void Run(Action<bool, string> check)
    {
        var root = Directory.CreateTempSubdirectory("notchbase-lists-");
        var disk = new StateStore(root.FullName);
        ExtensionCatalog Open(out IModuleListStorage lists)
        {
            var settings = disk.Load();
            var host = new ExtensionCatalog(settings, () => disk.Save(settings), _ => { });
            host.Sync(new Workspace(settings, host.Descriptors.Where(m => m.Id == "test.roundtrip")));
            lists = (IModuleListStorage)TestCard.Current!;
            return host;
        }

        try
        {
            var item = new string('a', 32_765) + "😀";
            var key = new string('k', 64);
            var rows = Enumerable.Repeat("row", 33).ToArray();
            using (Open(out var lists))
            {
                check(item.Length == IModuleListStorage.MaxItemLength && lists.WriteList("history", [item]) &&
                    DropText.IsAccepted(item + "a") && !lists.WriteList("history", [item + "a"]) &&
                    !lists.WriteList("history", [null!]) && lists.ReadList("history").SequenceEqual([item]),
                    "a valid text drop can exceed one list item by one UTF-16 unit without replacing prior data");
                var split = ("a" + item)[..IModuleListStorage.MaxItemLength];
                check(!lists.WriteList("history", [split]) && !lists.WriteList("\uDC00", rows) &&
                    lists.ReadList("history").SequenceEqual([item]),
                    "a split surrogate in an item or key cannot silently change on reopen");
                check(key.Length == IModuleListStorage.MaxKeyLength && lists.WriteList(key, rows) &&
                    !lists.WriteList(key + "k", rows) && !lists.WriteList(" ", rows) &&
                    lists.ReadList(key).SequenceEqual(rows),
                    "list keys allow 64 UTF-16 units and a single list can hold more than 32 items");
                check(Enumerable.Range(2, 30).All(i => lists.WriteList(i.ToString(), ["value"])) &&
                    IModuleListStorage.MaxLists == 32 && !lists.WriteList("extra", rows) &&
                    lists.WriteList(key, ["updated"]) && lists.WriteList(key, []) && lists.WriteList("extra", rows),
                    "at 32 lists a module can replace a list or remove one to make space");

                // Each item fits, but the serialized settings file would exceed 8 MiB.
                check(!lists.WriteList("history", Enumerable.Repeat(item, 256).ToArray()) &&
                    lists.ReadList("history").SequenceEqual([item]),
                    "a failed save leaves the active list intact");
            }
            using (Open(out var reopened))
                check(reopened.ReadList("history").SequenceEqual([item]) && reopened.ReadList(key).Count == 0 &&
                    reopened.ReadList("extra").SequenceEqual(rows),
                    "reopening preserves the last successful replacement and removal");
        }
        finally { root.Delete(true); }
    }
}
