using System.Diagnostics;
using NotchBase.Core;

internal static class SharedCardChecks
{
    private const string Probe = "--verify-installed-clock";
    private const string Zone = "Asia/Shanghai";
    private const string InvalidZone = "Asia/SHANGHAI";
    private const string UpdatedAuthor = "Cafe\u0301";

    // Run before any other check can warm the CLR's process-wide time zone cache.
    public static bool HandleProbe(string[] args)
    {
        if (args is not [Probe, var folder]) return false;
        bool rejected = CardFile.Zone(InvalidZone) == null;
        var store = new StateStore(folder);
        var restored = new Workspace(store.Load()).Cards.Values.Single();
        var exported = CardFile.Parse(File.ReadAllBytes(Path.Combine(folder, "clock.notchmodule")));
        Environment.ExitCode = rejected && store.RecoveryNotices.Count == 0 &&
            restored.Version == 2 && exported.Version == 2 &&
            restored.Author == UpdatedAuthor && exported.Author == UpdatedAuthor &&
            restored.Items.Single().Value == Zone && restored.Items.SequenceEqual(exported.Items) ? 0 : 1;
        return true;
    }

    public static void Run(Action<bool, string> check)
    {
        var folder = Directory.CreateTempSubdirectory("notchbase-clock-");
        try
        {
            var store = new StateStore(folder.FullName);
            var workspace = new Workspace(store.Load());
            var original = new SharedCard(1, "org.example.clock", "世界时钟", "Caf\u00e9", 1,
                [new("clock", "上海", Zone)]);
            var candidate = original with { Version = 2, Items = [new("clock", "上海", InvalidZone)] };
            var preview = workspace.Preview(original);
            check(CardFile.Zone(InvalidZone) == null, "preview cannot make mixed-case IANA identifiers valid");
            workspace.Install(preview);
            bool rejected = false;
            try { workspace.Preview(candidate); }
            catch (InvalidDataException) { rejected = true; }
            check(rejected && workspace.Cards[original.ModuleId].Version == 1,
                "reject mixed-case clock update and retain installed version");
            rejected = false;
            try { workspace.Preview(original with { Version = 2, Author = "Cafe" }); }
            catch (InvalidDataException) { rejected = true; }
            check(rejected, "different author is rejected even when just one accent differs");
            var update = workspace.Preview(original with { Version = 2, Author = UpdatedAuthor });
            check(update.Card.Author == UpdatedAuthor, "equivalent Unicode spelling accepted and kept verbatim");
            workspace.Install(update);
            store.Save(workspace.Settings);
            File.WriteAllBytes(Path.Combine(folder.FullName, "clock.notchmodule"),
                CardFile.Encode(workspace.Cards[original.ModuleId]));

            var start = new ProcessStartInfo(Environment.ProcessPath!) { UseShellExecute = false };
            if (string.Equals(Path.GetFileNameWithoutExtension(start.FileName), "dotnet", StringComparison.OrdinalIgnoreCase))
                start.ArgumentList.Add(typeof(SharedCardChecks).Assembly.Location);
            start.ArgumentList.Add(Probe);
            start.ArgumentList.Add(folder.FullName);
            using var child = Process.Start(start)!;
            if (!child.WaitForExit(15000))
            {
                child.Kill();
                throw new TimeoutException("Clock reload did not finish.");
            }
            check(child.ExitCode == 0, "cold process verifies clock spelling and exported author");
        }
        finally { folder.Delete(true); }
    }
}
