using System.IO;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using NotchBase.Core;
using NotchBase.FocusTimer;
using static NotchBase.Desktop.Program;

namespace NotchBase.Desktop;

internal static class FocusLabChecks
{
    private const string Id = "org.example.focus-lab";

    public static void Run(string folder)
    {
        var file = Path.GetFullPath("build/windows/plugins/FocusLab.notchplugin");
        var disk = new StateStore(folder);
        using (var app = new DesktopHost(disk, testing: true))
        {
            app.Options.ReduceMotion = true;
            app.Start(false);
            app.Workspace.Resize(2);
            app.Extensions.Install(app.Workspace, app.Extensions.Preview(app.Workspace, file), page: 1);
            app.Options.IslandModules = [Id];
            Require(app.Commit(), "install a second, independent timer on page two");
            Pump();
            Require(HasText(app, "25:00") && app.Workspace.Active(Workspace.Timer), "compact default and built-in coexist");
            Click(app, "查看轻计时");
            Require(app.Panel.Session.Page == 1 && HasText(app, "25:00"), "compact opens the independent timer");
            Click(app, "15 秒");
            Require(HasText(app, "00:15"), "choose seconds on the card");
            Snapshot(app.Panel.Surface, "focus-lab.png");
            Click(app, "开始");
            app.Panel.Collapse();
            PumpFor(1350);
            Require(!HasText(app, "00:15") && !Ticking(app), "the module drives live compact time");
            Click(app, "查看轻计时");
            Click(app, "暂停");
            var paused = SettingsChecks.Find<TextBlock>(app.Panel.Surface).Single(t => t.Text.Contains(':')).Text;
            PumpFor(1150);
            Require(HasText(app, paused), "paused time stays fixed");
            Click(app, "继续");
            Click(app, "重置");
            Require(HasText(app, "00:15"), "reset keeps selected duration");
            Click(app, "开始");
            Require(app.ChangeModule(Id, false) && app.ChangeModule(Id, true), "disable and re-enable the timer");
            Pump();
            Require(HasText(app, "00:15") && OverlayChecks.FindButton(app.Panel.Surface, "开始") != null,
                "activation restores duration without reviving a retired round");
            Click(app, "开始");
        }
        using var restored = new DesktopHost(new StateStore(folder), testing: true);
        restored.Start(false);
        Pump();
        Click(restored, "查看轻计时");
        Require(restored.Panel.Session.Page == 1 && HasText(restored, "00:15"), "page and duration survive a restart");
        Click(restored, "开始");
        restored.Options.Island = false;
        restored.Panel.Collapse();
        Pump();
        Require(!restored.Panel.IsVisible, "timer can run while entirely hidden");
        PumpFor(16300);
        Require(restored.Panel.Session.Expanded && restored.Panel.Session.Page == 1 && HasText(restored, "00:00") &&
            HasText(restored, "时间到") && Focus(restored).Clock.Status == TimerStatus.Ready, "hidden timer finishes independently");
        restored.Panel.Collapse();
        restored.Extensions.Resume();
        Pump();
        Require(!restored.Panel.Session.Expanded, "wake after completion never repeats the request");
        System.Console.WriteLine("PASS FocusLab install, compact, pause, reset, disable, restart and hidden deadline");
    }

    private static bool HasText(DesktopHost host, string text) =>
        SettingsChecks.Find<TextBlock>(host.Panel.Surface).Any(item => item.Text == text);

    private static void Click(DesktopHost host, string title)
    {
        var button = OverlayChecks.FindButton(host.Panel.Surface, title);
        Require(button is { IsEnabled: true }, "missing action " + title);
        button!.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
        Pump();
    }
}
