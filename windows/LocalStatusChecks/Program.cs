using System.Text;
using System.Text.Json;

var now = new DateTimeOffset(2026, 12, 20, 12, 0, 0, TimeSpan.Zero);
static void Check(bool condition, string reason)
{
    if (!condition) throw new InvalidOperationException(reason);
}

using var contracts = JsonDocument.Parse(File.ReadAllBytes("Tests/Contracts/local-status.json"));
foreach (var test in contracts.RootElement.EnumerateArray())
{
    string Value(string key) => test.GetProperty(key).GetString()!;
    var report = StatusReport.Parse(Encoding.UTF8.GetBytes(Value("json")));
    var result = report == null ? "invalid" : report.Expired(now) ? "expired" : "valid";
    Check(result == Value("expected"), $"Status contract {Value("name")} got {result}");
}
Console.WriteLine($"PASS {contracts.RootElement.GetArrayLength()} shared LocalStatus contracts");
const string zero = """{"title":"⏳","updatedAt":"2026-12-20T12:00:00Z","items":[{"label":"余额","percent":0}]}""";
foreach (var token in new[] { "-0", "0.0", "0e0" })
    Check(StatusReport.Parse(Encoding.UTF8.GetBytes(zero.Replace(":0}", ":" + token + "}"))) == null, "integer tokens");
foreach (var title in new[] { "a\\uFE0F", "\\u034F", "a\\u115F", "a\\u200B", "\\uD800" })
    Check(StatusReport.Parse(Encoding.UTF8.GetBytes(zero.Replace("⏳", title))) == null, "visible scalar text");
Check(StatusReport.Parse(Encoding.UTF8.GetBytes(zero.Replace("⏳", string.Concat(Enumerable.Repeat("🥛", 40))))) != null,
    "Unicode scalar length");
Check(StatusReport.Parse(Encoding.UTF8.GetBytes(zero.Replace("\"title\":", "\"title\":\"extra\",\"title\":"))) == null,
    "duplicate field rejected");

// macOS aliases /var to /private/var. Use the test output folder to keep the normal
// fixture outside any symlink. The redirect checks below use their own test paths.
var root = Directory.CreateDirectory(Path.Combine(AppContext.BaseDirectory, "local-status-" + Guid.NewGuid().ToString("N")));
try
{
    string Fixture(string name) => File.ReadAllText($"Examples/LocalStatus/{name}.json");
    string FilePath(string name) => Path.Combine(root.FullName, name);
    var path = FilePath("状态 old.json");
    Check(StatusFile.Read(path).Problem == StatusProblem.Missing, "missing file");
    string Contract(string name) => contracts.RootElement.EnumerateArray()
        .Single(test => test.GetProperty("name").GetString() == name).GetProperty("json").GetString()!;
    var quota = Fixture("Quota");
    File.WriteAllText(path, quota);
    Check(StatusFile.Read(path).Report?.Rows[0].Percent == 36, "read selected JSON");
    File.WriteAllText(path, Fixture("Services"));
    var services = StatusFile.Read(path).Report;
    Check(services is { Rows.Length: 3 } && services.Rows[0].Value == "运行正常" && services.Rows[2].Status == "error",
        "one failed service retains its peers");
    var padded = quota + new string(' ', 65536 - Encoding.UTF8.GetByteCount(quota));
    File.WriteAllText(path, padded);
    Check(StatusFile.Read(path).Report?.Rows[0].Percent == 36, "exactly 64 KiB");
    File.WriteAllText(path, padded + " ");
    Check(StatusFile.Read(path).Problem == StatusProblem.TooLarge, "file length over 64 KiB");
    File.WriteAllText(path, quota);
    Directory.CreateDirectory(FilePath("folder.json"));
    File.WriteAllText(FilePath("file.txt"), quota);
    foreach (string other in new[] { FilePath("folder.json"), FilePath("file.txt"), "relative.json",
        Path.Combine(root.FullName, "folder.json", "..", "状态 old.json"),
        @"\\example.invalid\share\demo.json", @"\\.\pipe\sample.json", "https://example.invalid/demo.json" })
        Check(StatusFile.Read(other).Report == null, "local regular JSON files only");
    var link = FilePath("alias.json");
    try
    {
        File.CreateSymbolicLink(link, path);
        Check(StatusFile.Read(link).Report == null, "skip symbolic links");
    }
    catch (UnauthorizedAccessException) when (OperatingSystem.IsWindows())
    {
        Console.WriteLine("SKIP symbolic link creation unavailable for this account");
    }
    Console.WriteLine("PASS LocalStatus data files, size and path boundaries");

    var selection = new StatusSelection();
    bool Refresh()
    {
        var read = selection.Begin()!;
        return selection.Accept(read, StatusFile.Read(read.Path, read.Token));
    }
    selection.Choose(path);
    Check(Refresh() && selection.Compact(now) == "36%", "first load");
    File.WriteAllText(path, "{");
    Check(Refresh() && selection.Current.Problem == StatusProblem.Invalid &&
        selection.Current.Report?.Title == "开发额度" && selection.Compact(now) != "36%", "retain last good, indicate invalid");
    File.Delete(path);
    Check(Refresh() && selection.Current.Problem == StatusProblem.Missing &&
        selection.Current.Report?.Rows[0].Percent == 36, "missing and malformed are distinct");
    File.WriteAllText(path, Contract("zero"));
    Check(Refresh() && selection.Compact(now) == "0%", "recovered zero is real data");
    var old = selection.Begin()!;
    Check(selection.Begin() == null, "at most one read");
    var past = StatusFile.Read(old.Path);
    selection.Choose(FilePath("next.json"));
    Check(selection.Current.Report == null && old.Token.IsCancellationRequested && !selection.Accept(old, past),
        "new selection immediately discards the old value and late callbacks");
    Check(Refresh() && selection.Current.Problem == StatusProblem.Missing && selection.Current.Report == null,
        "new source never inherits previous values");
    selection.Choose(path);
    var hidden = selection.Begin()!;
    selection.Cancel();
    Check(!selection.Accept(hidden, past) && selection.Current.Report == null, "hide cancels work");
    File.WriteAllText(path, Contract("expires now"));
    Check(Refresh() && selection.Compact(now.AddSeconds(-1)) == "36%" && selection.Compact(now) == "已过期",
        "expiry changes at the exact deadline");
    Check(selection.Current.NextDelay(now.AddMinutes(-2)) == TimeSpan.FromSeconds(30) &&
        selection.Current.NextDelay(now.AddSeconds(-2)) == TimeSpan.FromSeconds(2) &&
        selection.Current.NextDelay(now) == TimeSpan.FromSeconds(30), "deadline advances the next visible refresh once");
    var same = selection.Current;
    Check(Refresh() && selection.Current.SameContent(same), "unchanged read does not require rebuilding visible rows");
    File.WriteAllText(path, Fixture("Services"));
    Check(Refresh() && !selection.Current.SameContent(same) && selection.Compact(now) == "有异常",
        "failed service visible on compact indicator");
    selection.Choose(null);
    Check(selection.Current.Report == null && selection.Begin() == null, "forget source on clear");
    Console.WriteLine("PASS LocalStatus failure, zero, change, recovery, cancel and expiry");
}
finally { root.Delete(recursive: true); }
