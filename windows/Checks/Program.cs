using System.Text;
using System.Text.Json;
using NotchBase.Core;

if (SharedCardChecks.HandleProbe(args)) return;
var root = new DirectoryInfo(Environment.CurrentDirectory);
while (root is not null && !File.Exists(Path.Combine(root.FullName, "VERSION"))) root = root.Parent;
if (root is null) throw new InvalidOperationException("Run within the repository.");
Directory.SetCurrentDirectory(root.FullName);
var count = 0;
void Check(bool ok, string name)
{
    if (!ok) throw new Exception($"Failed: {name}");
    count++;
}
using (var cases = JsonDocument.Parse(File.ReadAllBytes("Tests/Contracts/cards.json")))
{
    foreach (var item in cases.RootElement.EnumerateArray())
    {
        bool valid;
        try { CardFile.Parse(Encoding.UTF8.GetBytes(item.GetProperty("json").GetString()!)); valid = true; }
        catch (InvalidDataException) { valid = false; }
        Check(valid == item.GetProperty("valid").GetBoolean(), $"shared contract {item.GetProperty("name")}");
    }
}
foreach (var file in new[] { "WorldClock", "Markdown", "NotchBase" })
{
    var source = Path.GetFullPath($"Examples/SharedCards/{file}.notchmodule");
    var card = CardFile.Read(source);
    var exported = CardFile.Encode(card);
    Check(CardFile.Parse(exported).Items.SequenceEqual(card.Items), $"reopened {file}");
}
var fromMac = CardFile.Read(Path.GetFullPath("Tests/Contracts/MacExport.notchmodule"));
Check(fromMac.Id == "org.example.card-1" && fromMac.Title == "我的卡片" && fromMac.Author == "作者" &&
      fromMac.Items.SequenceEqual([
          new CardItem("clock", "上海", "Asia/Shanghai"),
          new CardItem("link", "文档", "https://docs.example.org/doc/%E6%96%87?a=1#read"),
          new CardItem("copy", "引文", "\t引号 \"，冒号 :，反斜杠 \\，括号 [},]\n第二行 ☕")
      ]), "open Swift export with clock, escaped text and HTTPS link");
var profile = new Workspace(new Preferences());
Check(profile.OnPage(0).Select(m => m.Id).SequenceEqual(["system-monitor", "file-shelf", "text-shelf"]), "first page");
Check(profile.OnPage(1).Select(m => m.Id).SequenceEqual(["focus-timer", "quick-access"]), "second page");
Check(profile.Settings.Pages == 2 && profile.Modules.Count == 5 && !profile.Settings.Island, "first launch");
profile.Assign("text-shelf", 1);
profile.Move("text-shelf", -1);
Check(profile.OnPage(1).Select(m => m.Id).SequenceEqual(["focus-timer", "text-shelf", "quick-access"]), "move inside page");
profile.SetEnabled("text-shelf", false);
profile.Resize(1);
profile.SetEnabled("text-shelf", true);
Check(profile.OnPage(0).Count() == 5, "resize covers inactive modules too");
profile.Resize(3);
profile.Remove("focus-timer");
Check(profile.Find("focus-timer")!.Removed && !profile.OnPage(0).Any(m => m.Id == "focus-timer"), "removed timer");
profile.Restore("focus-timer");
Check(profile.Find("focus-timer")!.Active, "restore built-in");
var clock = CardFile.Read(Path.GetFullPath("Examples/SharedCards/WorldClock.notchmodule"));
var preview = profile.Preview(clock);
Check(profile.Find(clock.ModuleId) == null, "preview has no effects");
profile.Install(preview);
profile.Assign(clock.ModuleId, 2);
profile.SetEnabled(clock.ModuleId, false);
var upgrade = profile.Preview(clock with { Version = 2 });
profile.Install(upgrade);
Check(profile.Find(clock.ModuleId) is { Enabled: false, Page: 2 } && profile.Cards[clock.ModuleId].Version == 2, "upgrade in place");
void Reject(Action operation, string name)
{
    try { operation(); }
    catch (InvalidDataException) { Check(true, name); return; }
    throw new Exception("Accepted " + name);
}
Reject(() => profile.Install(upgrade), "repeated confirmation");
Reject(() => profile.Preview(clock with { Version = 3, Author = "Another" }), "changed author");
Reject(() => profile.Preview(clock), "downgrade");
profile.Remove(clock.ModuleId);
Check(profile.Find(clock.ModuleId) == null && profile.Cards.Count == 0, "remove shared card completely");
var sandbox = Directory.CreateTempSubdirectory("notchbase-checks-").FullName;
try
{
    var disk = new StateStore(sandbox);
    var prefs = disk.Load();
    var shelves = new Shelves(prefs, disk);
    var first = Path.Combine(sandbox, "新 项目");
    var second = Path.Combine(sandbox, "备忘.txt");
    Directory.CreateDirectory(first);
    File.WriteAllText(second, "keep");
    shelves.AddFiles([first, second, first]);
    shelves.AddFiles([second]);
    Check(shelves.Paths.SequenceEqual([second, first]), "ordered deduplication");
    shelves.EndDrag([second], copied: false);
    Check(shelves.Paths.Count == 2, "cancel drag");
    shelves.EndDrag([second], copied: true);
    Check(shelves.Paths.Count == 2, "keep default on success");
    string original = "  引文\n\tindented\r\n";
    shelves.PutText(original);
    shelves.PutText("abc");
    shelves.PutText(original);
    Check(shelves.Texts.SequenceEqual([original, "abc"]), "preserve text, move duplicate first");
    shelves.Undo();
    Check(shelves.Texts.SequenceEqual(["abc", original]), "undo duplicate move");
    shelves.PutText("revised", "abc");
    Reject(() => shelves.PutText(new string('好', 22000)), "exceeds text byte limit");
    var saved = new Workspace(prefs);
    saved.Install(saved.Preview(clock));
    saved.Resize(5);
    saved.Assign(Workspace.Text, 4);
    saved.SetEnabled(Workspace.Text, false);
    disk.Save(prefs);
    var again = new Workspace(new StateStore(sandbox).Load());
    Check(again.Settings.Pages == 5 && again.Find(Workspace.Text) is { Page: 4, Active: false } && again.Cards.ContainsKey(clock.ModuleId), "load layout and clock");
    var recovered = new Shelves(again.Settings, disk);
    Check(recovered.Paths.SequenceEqual([second, first]) && recovered.Texts.SequenceEqual(["revised", original]), "relaunch");
    recovered.SetRestoration(Workspace.Text, false);
    recovered.SetRestoration(Workspace.Files, false);
    recovered.PutText("never persist");
    Check(recovered.Texts.Count == 3, "opt out keeps live list");
    var next = new Shelves(disk.Load(), disk);
    Check(next.Texts.Count == 0 && next.Paths.Count == 0, "opt out forgets records at relaunch");
    recovered.SetRestoration(Workspace.Files, true);
    again.Settings.ConsumeFiles = true;
    recovered.EndDrag([second], copied: true);
    Check(recovered.Paths.SequenceEqual([first]), "consume after success");
    recovered.Clear(Workspace.Files);
    Check(File.ReadAllText(second) == "keep" && Directory.Exists(first), "clear preserves originals");
    Reject(() => recovered.AddFiles(["relative.txt"]), "relative path");
}
finally { Directory.Delete(sandbox, true); }
RecoveryChecks.Run(Check, clock);
SharedCardChecks.Run(Check);
FileSelectionChecks.Run(Check);
long now = 0;
var focus = new Countdown(new Preferences(), () => now);
focus.Select(true);
focus.SetSeconds(30);
focus.Start();
now = 1501;
focus.Pause();
Check(focus.Seconds == 29 && focus.Status == TimerStatus.Paused, "pause with fractional seconds");
focus.Adjust(15);
now += 100000;
focus.Start();
now += 43498;
Check(focus.Seconds == 1 && !focus.Tick(), "resume preserves fraction");
now++;
Check(focus.Tick() && !focus.Tick() && focus.Status == TimerStatus.Finished, "finish once");
focus.Reset();
Check(focus.Rest && focus.Seconds == 45, "repeat rest with adjustments");
focus.Select(false);
Check(focus.Seconds == 1500, "independent defaults");
focus.SetSeconds(3661);
focus.Start();
now += 5000;
focus.Pause();
focus.SetSeconds(123);
focus.Reset();
Check(focus.Seconds == 128, "editing remaining preserves elapsed");
focus.Start();
now += 24 * 3600 * 1000;
Check(focus.Tick(), "resume after sleep");
focus.NextPhase();
Check(focus.Rest && focus.Seconds == 45 && focus.Status == TimerStatus.Ready, "next preset");
focus.SetSeconds(0);
focus.Start();
Check(focus.Status == TimerStatus.Ready, "zero stays ready");
var layout = new Workspace(new Preferences());
var session = new PanelSession(layout);
session.Open(1, 0);
session.TogglePin();
session.TogglePreview(0);
Check(session.Expanded && session.Page == 0 && session.PreviewPage == 0, "preview over pinned page");
session.TogglePreview(0);
Check(session.Pinned && session.Page == 1 && session.PreviewPage == null, "repeat preview restores pinned page");
session.Collapse();
session.TogglePreview(1);
session.TogglePreview(1);
Check(!session.Expanded && !session.Pinned, "repeat preview ends preview");
session.Open(0, 0);
session.ProtectResize(1500);
Check(!session.ShouldClose(false, false, 1600) && !session.ShouldClose(false, false, 2050), "shrink keeps short grace");
Check(!session.ShouldClose(true, false, 2100) && !session.ShouldClose(false, false, 2500), "pointer returned");
Check(session.ShouldClose(false, false, 3000), "hide after true exit");
session.Navigate(-1, 5000);
Check(session.Page == 1, "wrap backwards");
session.Resize(1);
Check(session.Page == 0, "clamp shown page");
Check(session.Target(true, true) == Workspace.Files, "drag files before text");
layout.SetEnabled(Workspace.Files, false);
Check(session.Target(true, true) == null && session.Target(false, true) == Workspace.Text, "no path text fallback");
layout.SetEnabled(Workspace.Text, false);
Check(session.Target(false, true) == null, "no disabled recipients");
PanelChecks.Run(Check);
Check(EdgePolicy.Decide(new(true, true, true, false, false, true, false, false)) == EdgeAction.None, "window snap passes through");
Check(EdgePolicy.Decide(new(true, true, false, false, false, true, false, false)) == EdgeAction.ArmDrop, "held at top arms target");
Check(EdgePolicy.Decide(new(true, false, false, false, true, true, false, false)) == EdgeAction.None, "fullscreen stays untouched");
Check(EdgePolicy.Decide(new(true, false, false, false, false, true, true, false)) == EdgeAction.Open, "hover opens after dwell");
foreach (string zone in new[] { "asia/shanghai", "ASIA/SHANGHAI", "Asia//Shanghai", "Asia/Shanghai/" })
    Check(CardFile.Zone(zone) == null, "reject noncanonical zone " + zone);
var midnight = new DateTimeOffset(2026, 12, 31, 23, 7, 0, TimeSpan.Zero);
var shanghai = CardFile.Zone("Asia/Shanghai")!;
var eastern = CardFile.Zone("America/New_York")!;
Check(WorldClock.At(midnight, shanghai) == ("明天", "07:07"), "world clock crossing into a new year");
Check(WorldClock.At(midnight.AddHours(2), eastern) == ("昨天", "20:07"), "world clock prior day");
Check(WorldClock.At(midnight.AddMonths(-6), eastern) == ("今天", "19:07"), "world clock summer time");
Check(WorldClock.At(midnight.ToOffset(TimeSpan.FromHours(8)), shanghai) == ("今天", "07:07"), "day relative to local zone");
Console.WriteLine($"PASS {count} Windows core checks");
