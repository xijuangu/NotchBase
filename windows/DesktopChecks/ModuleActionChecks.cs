using System;
using System.IO;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using NotchBase.Core;
using static NotchBase.Desktop.Program;

namespace NotchBase.Desktop;

internal static class ModuleActionChecks
{
    private const string Id = "org.example.action";

    public static void Run(string folder)
    {
        Directory.CreateDirectory(folder);
        var package = Path.Combine(folder, "action.notchplugin");
        var dll = File.ReadAllBytes(Path.Combine(AppContext.BaseDirectory, "ActionFixture.dll"));
        var trace = Path.Combine(folder, "starts.txt");
        const string key = "NOTCHBASE_ACTION_TRACE";
        var previous = Environment.GetEnvironmentVariable(key);
        Environment.SetEnvironmentVariable(key, trace);
        try
        {
            using var app = new DesktopHost(new StateStore(folder), testing: true);
            app.Options.ReduceMotion = true;
            app.Start(false);
            PluginReview Prepare(string version, params string[] capabilities)
            {
                var data = PluginFile.Pack(dll, "Example", version);
                if (capabilities.Length > 0) PluginChecks.WriteWithRequirements(package, data, capabilities);
                else File.WriteAllBytes(package, data);
                return app.Extensions.Preview(app.Workspace, package);
            }
            bool Rejected(PluginReview review)
            {
                try { app.Extensions.Install(app.Workspace, review); return false; }
                catch (IOException error) { return error.Message.Contains("模块功能声明"); }
            }

            var initial = OpenMenu(app);
            Require(Group(initial) == null, "no module actions before trust");
            Snapshot(initial, "module-actions-before.png");
            Click((MenuItem)initial.Items[0]);
            Require(app.Panel.Session.Expanded, "the tray's own open command works while its menu is tracking");
            initial.IsOpen = false;
            Pump();
            var hide = OpenMenu(app);
            Click((MenuItem)hide.Items[0]);
            Require(!app.Panel.Session.Expanded, "the tray can collapse a passive panel opened manually");
            hide.IsOpen = false;
            Pump();

            var legacy = Prepare("1.0.0");
            Require(!File.Exists(trace) && Rejected(legacy) && !File.Exists(trace) && !app.IsPlugin(Id),
                "a format 1 module cannot add undeclared actions or run its constructor");
            app.Extensions.Install(app.Workspace, Prepare("1.0.0", "actions"));
            Require(File.ReadAllLines(trace).Length == 1, "matching declaration enables the module");
            foreach (var extra in new[] { "fileDrop", "textDrop" })
            {
                var update = Prepare("1.1.0", "actions", extra);
                Require(Rejected(update) && File.ReadAllLines(trace).Length == 1 &&
                    app.Extensions.InstalledPlugin(Id) is
                        { Version: "1.0.0", Diagnostic: { Stage: PluginStage.Verify, Recovery: PluginRecovery.Kept } } &&
                    app.Extensions.CreateView(Id) is TextBlock { Text: "就绪" },
                    $"unimplemented {extra} leaves the approved module active without starting the update");
            }
            var menu = OpenMenu(app);
            var group = Group(menu)!;
            Require(group != null && group.Items.OfType<MenuItem>().Select(item => item.Header)
                .SequenceEqual(["记一次", "模拟失败"]), "the enabled module contributes a named submenu");
            Snapshot(menu, "module-actions.png");
            group!.IsSubmenuOpen = true;
            Pump();
            var add = (MenuItem)group.Items[0];
            var failure = (MenuItem)group.Items[1];
            Require(add.IsVisible && failure.IsVisible, "both choices are visible in the open submenu");
            Snapshot((FrameworkElement)PresentationSource.FromVisual(add)!.RootVisual, "module-action-choices.png");
            Click(failure);
            Click(add);
            Require(app.Extensions.CreateView(Id) is TextBlock { Text: "1" },
                "a failing callback leaves its sibling usable");
            menu.IsOpen = false;
            Pump();

            var disabled = OpenMenu(app);
            var retired = (MenuItem)Group(disabled)!.Items[0];
            Require(app.ChangeModule(Id, false) && !disabled.IsOpen, "disabling closes an open action menu");
            var inactive = OpenMenu(app);
            Require(Group(inactive) == null && app.ChangeModule(Id, true), "a disabled module has no menu");
            inactive.IsOpen = false;
            Click(retired);
            Require(app.Extensions.CreateView(Id) is TextBlock { Text: "1" },
                "re-enabling the same package never revives the old menu");

            var replacing = OpenMenu(app);
            retired = (MenuItem)Group(replacing)!.Items[0];
            app.Extensions.Install(app.Workspace, Prepare("1.1.0", "actions"));
            Click(retired);
            Require(!replacing.IsOpen && app.Extensions.CreateView(Id) is TextBlock { Text: "1" },
                "a menu opened before replacement cannot invoke the new module");
            File.Delete(package);
            app.Dispose();

            using (var safe = new DesktopHost(new StateStore(folder), testing: true, safeMode: true))
            {
                safe.Start(false);
                var paused = OpenMenu(safe);
                Require(Group(paused) == null, "safe mode preserves built-in actions only");
                paused.IsOpen = false;
                Pump();
            }
            using var reopened = new DesktopHost(new StateStore(folder), testing: true);
            reopened.Start(false);
            var restored = OpenMenu(reopened);
            var increment = (MenuItem)Group(restored)!.Items[0];
            Click(increment);
            Require(reopened.Extensions.CreateView(Id) is TextBlock { Text: "2" },
                "the approved local copy supplies a fresh callback after restart");
            reopened.Extensions.Change(reopened.Workspace, Id, null);
            Click(increment);
            Require(!restored.IsOpen && !reopened.Options.ExtensionData.ContainsKey(Id) && !reopened.IsPlugin(Id),
                "removal retires the menu and cannot recreate module data");
            Console.WriteLine("PASS module action consent, menu, failures, replacement, restart and retirement");
        }
        finally { Environment.SetEnvironmentVariable(key, previous); }
    }

    internal static ContextMenu OpenMenu(DesktopHost app)
    {
        app.OpenActions();
        Pump();
        var menu = PresentationSource.CurrentSources.OfType<PresentationSource>()
            .Select(source => source.RootVisual).OfType<UIElement>()
            .SelectMany(SettingsChecks.Find<ContextMenu>).Single(m => m.IsOpen);
        var titles = menu.Items.OfType<MenuItem>().Select(item => item.Header).ToList();
        Require(titles.Contains("常用入口") && titles.Contains("在面板中显示") &&
            titles.Contains("导入模块…") && titles.Contains("退出 NotchBase"),
            "module actions preserve built-in menu items");
        return menu;
    }

    private static MenuItem? Group(ContextMenu menu) =>
        menu.Items.OfType<MenuItem>().SingleOrDefault(item => Equals(item.Header, "模块  ·  随手记"));

    private static void Click(MenuItem item)
    {
        item.RaiseEvent(new RoutedEventArgs(MenuItem.ClickEvent));
        Pump();
    }
}
