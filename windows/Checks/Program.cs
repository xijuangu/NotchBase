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
Check(profile.OnPage(0).Select(m => m.Id).SequenceEqual([Workspace.Monitor, Workspace.Timer, Workspace.Links]),
    "one page with monitor, timer and shortcuts");
Check(profile.Settings.Pages == 1 && profile.Modules.Count == 3 && Workspace.BuiltIns.Count == 3,
    "first launch");
Check(profile.Settings is { Island: true, Hover: false, IslandOpacity: 70, CloseDelay: 250 },
    "new users click a 70% island, with a 250 ms exit delay");
var initialSession = new PanelSession(profile);
initialSession.Open(null, 0, 0);
Check(!initialSession.ShouldClose(false, false, 30) && !initialSession.ShouldClose(false, false, 279) &&
    initialSession.ShouldClose(false, false, 280), "exit delay starts on leave");
Check(!initialSession.ShouldClose(true, false, 290) && !initialSession.ShouldClose(false, false, 310),
    "coming back resets the delay");
Check(EdgePolicy.Decide(new(true, false, false, false, false, profile.Settings.Hover, true, false)) == EdgeAction.None,
    "dwell does not open the default island");
profile.Resize(2);
profile.Assign(Workspace.Timer, 1);
profile.Assign(Workspace.Links, 1);
profile.Move(Workspace.Links, -1);
Check(profile.OnPage(1).Select(m => m.Id).SequenceEqual([Workspace.Links, Workspace.Timer]), "move inside page");
profile.SetEnabled(Workspace.Timer, false);
profile.Resize(1);
profile.SetEnabled(Workspace.Timer, true);
Check(profile.OnPage(0).Count() == 3, "resize covers inactive modules too");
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
    var saved = new Workspace(prefs);
    saved.Install(saved.Preview(clock));
    saved.Resize(5);
    saved.Assign(Workspace.Links, 4);
    saved.SetEnabled(Workspace.Links, false);
    disk.Save(prefs);
    var again = new Workspace(new StateStore(sandbox).Load());
    Check(again.Settings.Pages == 5 && again.Find(Workspace.Links) is { Page: 4, Active: false } &&
        again.Cards.ContainsKey(clock.ModuleId), "load layout and clock");
}
finally { Directory.Delete(sandbox, true); }
RecoveryChecks.Run(Check, clock);
SharedCardChecks.Run(Check);
FileSelectionChecks.Run(Check);
Check(DropText.IsAccepted("日程 🌟\r\n\t备注"), "drop text keeps Unicode and line breaks");
Check(DropText.IsAccepted(new string('字', 21845) + "a"), "exactly 64 KiB in UTF-8");
foreach (var text in new[] { null, "", "\r\t\n ", "a\0b", "x\u001by", "x\u0085y", "\ud800",
                             new string('a', 65537), new string('字', 21846) })
    Check(!DropText.IsAccepted(text), "invalid, blank or oversized drop text");
PluginChecks.Run(Check);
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
layout.Resize(2);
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
PanelChecks.Run(Check);
Check(EdgePolicy.Decide(new(true, true, true, false, false, true, false, false)) == EdgeAction.None, "window snap passes through");
Check(EdgePolicy.Decide(new(true, true, false, false, false, true, false, false)) == EdgeAction.None, "held at top leaves drag to other apps");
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
