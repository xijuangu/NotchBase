using System.IO;
using System.Windows;
using System.Windows.Controls;
using Fixtures;
using NotchBase.Core;
using NotchBase.Desktop;
using NotchBase.SDK;

internal static class Program
{
    private static int passed;
    private static void Check(bool condition, string name)
    {
        if (!condition) throw new InvalidOperationException(name);
        passed++;
    }

    [STAThread]
    private static void Main()
    {
        var app = new Application { ShutdownMode = ShutdownMode.OnExplicitShutdown };
        NativePluginChecks.Run(Check);
        ModuleLayoutChecks.Run(Check);
        ModuleActionChecks.Run(Check);
        CheckCardSettings();
        CheckLocalSafeMode();
        CheckExample(app);
        const string id = "test.roundtrip";
        var settings = new Preferences();
        var messages = new List<string>();
        var saves = 0;
        bool fail = false;
        using var host = new ExtensionCatalog(settings, () =>
        {
            if (fail) throw new IOException("Failed to save");
            saves++;
        }, messages.Add);
        var workspace = new Workspace(settings, host.Descriptors);
        Check(workspace.Info(id).Title == "临时模块" && workspace.Find("shared.module") == null, "duplicate and reserved identifiers");
        workspace.SetEnabled(id, false);
        host.Sync(workspace);
        Check(TestCard.Started == 0, "inactive modules skip construction");
        Check(host.CreateView("test.faulted") is TextBlock { Text.Length: > 0 }, "activation failure stays local");
        Check(host.CreateView("test.bad-view") is TextBlock { Text.Length: > 0 }, "view failure stays local");
        workspace.SetEnabled(id, true);
        host.Sync(workspace);
        host.Sync(workspace);
        Check(TestCard.Started == 1, "activate once");
        var context = TestCard.Current!;
        var surface = (IModulePresentation)context;
        int reveals = 0, resumes = 0;
        host.Reveal = target => target == id && ++reveals > 0;
        bool reentered = false;
        var visible = new List<bool>();
        surface.VisibilityChanged += shown =>
        {
            visible.Add(shown);
            reentered |= surface.RequestReveal();
        };
        surface.Resumed += () => resumes++;
        Check(!surface.IsVisible, "activation alone does not make a module visible");
        string? label = null;
        CompactIndicator? latest = null;
        void Display(string key, CompactIndicator? status)
        {
            if (key != id) return;
            latest = status;
            label = status?.Text;
        }
        surface.SetCompactText("00:12");
        host.Present([id], Display);
        host.Present([id], Display);
        Check(label == "00:12" && surface.IsVisible && visible.SequenceEqual([true]) && !reentered,
            "first compact presentation uses the latest status and ignores nested reveals");
        surface.SetCompactText("00:11");
        Check(label == "00:11", "compact changes reach the existing presentation immediately");
        var indicator = (ICompactIndicatorHost)context;
        var quota = new CompactIndicator(Text: "示例", Value: "68%", Progress: .68, Icon: "\uE896",
            Alignment: CompactAlignment.Trailing, Width: CompactWidth.Flexible(72, 138));
        indicator.SetCompactIndicator(quota);
        Check(latest == quota, "the active host receives one complete indicator");
        Check(!Task.Run(() => { indicator.SetCompactIndicator(null); return latest != quota; }).GetAwaiter().GetResult(),
            "background submissions leave the visible indicator alone");
        indicator.SetCompactIndicator(quota with { Progress = double.NaN });
        Check(latest == null, "invalid progress restores the module title");
        indicator.SetCompactIndicator(quota);
        surface.SetCompactText("示例");
        Check(latest == new CompactIndicator(Text: "示例"), "a plain status replaces all structured fields");
        foreach (var invalid in new[] { "", "a\nb", "\u202e", "\ud800", "\ue000", "\u034f", new string('a', 25) })
        {
            surface.SetCompactText("ok");
            surface.SetCompactText(invalid);
            Check(label == null, "invalid status restores the launcher");
        }
        host.Present([]);
        surface.SetCompactText("00:10");
        host.Resume();
        Check(!surface.IsVisible && label == null && resumes == 1 && surface.RequestReveal() && reveals == 1,
            "hidden status is detached while a deadline can request presentation");
        host.Present([id], Display);
        Check(label == "00:10" && visible.SequenceEqual([true, false, true]), "returning sees the current status");
        Check(context.Write("count", "3") && saves == 1, "stored value");
        Check(context.Write("count", "3") && saves == 1, "unchanged value");
        Check(!context.Write("oversized", new string('A', 4097)), "oversized value");
        Check(!Task.Run(() => context.Write("count", "8")).GetAwaiter().GetResult(), "background callback rejected");
        fail = true;
        Check(!context.Write("count", "7") && context.Read("count") == "3", "failed save rolls back");
        fail = false;
        Check(context.Write("option", "value") && context.Write("option", null) &&
              context.Read("option") == null, "clear preference");
        Check(host.CreateView(id) is TextBlock { Text: "3" }, "create view");
        workspace.Remove(id);
        host.Sync(workspace);
        host.Resume();
        surface.SetCompactText("stale");
        indicator.SetCompactIndicator(quota);
        indicator.InvalidateCompactLayout();
        Check(!surface.IsVisible && !surface.RequestReveal() && !reentered && resumes == 1 &&
            label == "00:10" && visible.SequenceEqual([true, false, true, false]), "retired presentation loses all access");
        Check(TestCard.Stopped == 1 && !context.Write("count", "99"), "stale handle");
        workspace.Restore(id);
        host.Sync(workspace);
        Check(TestCard.Started == 2 && TestCard.Current!.Read("count") == "3", "restore");
        host.Dispose();
        host.Dispose();
        Check(TestCard.Stopped == 2 && messages.Any(m => m.Contains("清理")), "release despite cleanup failure");
        ModuleListChecks.Run(Check);
        Console.WriteLine($"PASS {passed} Windows SDK checks");
    }

    private static void CheckLocalSafeMode()
    {
        const string id = "org.example.settings";
        foreach (bool local in new[] { false, true })
        {
            var options = new Preferences();
            using var catalog = new ExtensionCatalog(options, () => { }, Console.WriteLine, safeMode: true);
            catalog.Bundle<SettingsFixture.SettingsCard>(availableInSafeMode: local);
            var workspace = new Workspace(options, catalog.Descriptors, catalog.Bundles);
            catalog.Sync(workspace);
            Check(catalog.HasSettings(id) == local && (catalog.CreateView(id) is Button) == local,
                "only explicitly registered local bundles can run in safe mode");
        }
    }

    private static void CheckCardSettings()
    {
        const string id = "org.example.settings";
        var settings = new Preferences();
        using var host = new ExtensionCatalog(settings, () => { }, Console.WriteLine);
        host.Bundle<SettingsFixture.SettingsCard>();
        var workspace = new Workspace(settings, host.Descriptors, host.Bundles);
        foreach (var module in host.Descriptors) workspace.SetEnabled(module.Id, false);
        host.Sync(workspace);
        string? presented = null;
        host.OpenSettings = source =>
        {
            host.Configure(source, dialog =>
            {
                try { presented = Descendants(dialog).OfType<TextBlock>().Single().Text; }
                finally { dialog.Close(); }
            });
            return presented != null;
        };
        var button = (Button)host.CreateView(id);
        Click(button);
        Check(button.Content is "暂不可用" && presented == null, "a hidden card cannot open settings");
        host.Present([id]);
        Click(button);
        Check(button.Content is "已打开" && presented == "每日阅读目标", "a visible card opens its own settings");
        presented = null;
        workspace.SetEnabled(id, false);
        host.Sync(workspace);
        Click(button);
        Check(button.Content is "暂不可用" && presented == null, "a disabled card cannot open settings");
        workspace.SetEnabled(id, true);
        host.Sync(workspace);
        host.Present([id]);
        Click(button);
        Check(button.Content is "暂不可用" && presented == null, "an old card cannot open a replacement's settings");
        var current = (Button)host.CreateView(id);
        Click(current);
        Check(current.Content is "已打开" && presented == "每日阅读目标", "re-enabled card owns its settings");
    }

    private static void CheckExample(Application app)
    {
        const string id = "org.example.counter";
        var folder = Directory.CreateTempSubdirectory("notchbase-sdk-");
        try
        {
            var store = new StateStore(folder.FullName);
            var prefs = store.Load();
            prefs.ExtensionData["test.roundtrip"] = new() { ["count"] = "41" };
            using var host = new ExtensionCatalog(prefs, () => store.Save(prefs), Console.WriteLine);
            var workspace = new Workspace(prefs, host.Descriptors);
            workspace.SetEnabled("test.roundtrip", false);
            workspace.Resize(2);
            workspace.Assign(id, 1);
            host.Sync(workspace);
            Check(host.HasSettings(id), "counter settings registered");
            var counter = host.CreateView(id);
            Click(Find<Button>(counter, "Increment"));
            Click(Find<Button>(counter, "Increment"));
            Check(prefs.ExtensionData[id]["count"] == "2", "counter increments");
            Check(prefs.ExtensionData["test.roundtrip"]["count"] == "41", "module-local storage");
            var next = host.CreateView(id);
            Check(!ReferenceEquals(counter, next), "fresh view on page change");
            Click(Find<Button>(next, "Decrement"));
            Check(prefs.ExtensionData[id]["count"] == "1", "counter survives page change");
            workspace.SetEnabled(id, false);
            host.Sync(workspace);
            Click(Find<Button>(counter, "Increment"));
            Check(prefs.ExtensionData[id]["count"] == "1", "old views retire on disable");
            bool rolledBack = false, configured = false;
            app.Dispatcher.InvokeAsync(() =>
            {
                var dialog = app.Windows.Cast<Window>().Single();
                try
                {
                    var choice = Find<ComboBox>(dialog, "Goal");
                    choice.SelectedItem = 4;
                    // Hold the old file open without delete sharing, so Windows rejects replacement.
                    using (File.OpenRead(Path.Combine(folder.FullName, "settings.json")))
                        choice.SelectedItem = 12;
                    rolledBack = choice.SelectedItem is 4 && prefs.ExtensionData[id]["goal"] == "4";
                    choice.SelectedItem = 12;
                    configured = true;
                }
                finally { dialog.Close(); }
            });
            host.Configure(id, dialog => dialog.ShowDialog());
            Check(rolledBack, "failed goal change restores the saved selection");
            Check(configured && prefs.ExtensionData[id]["goal"] == "12", "retry same goal while inactive");
            host.Dispose();
            var reopened = store.Load();
            var messages = new List<string>();
            using var loaded = new ExtensionCatalog(reopened, () => store.Save(reopened), messages.Add);
            var copy = new Workspace(reopened, loaded.Descriptors);
            Check(copy.Find(id) is { Enabled: false, Page: 1 }, "restore module preferences");
            copy.SetEnabled(id, true);
            loaded.Sync(copy);
            var active = loaded.CreateView(id);
            var increment = Find<Button>(active, "Increment");
            Click(increment);
            Check(reopened.ExtensionData[id]["count"] == "2" &&
                  reopened.ExtensionData[id]["goal"] == "12", "restart restores count and goal");
            for (int i = 0; i < 11; ++i) Click(increment);
            Check(reopened.ExtensionData[id]["count"] == "13" && messages.Count(m => m == "目标达成") == 1,
                "notify when reaching the goal from below");
            Click(Find<Button>(active, "Decrement"));
            Check(reopened.ExtensionData[id]["count"] == "12" && messages.Count(m => m == "目标达成") == 1,
                "decreasing to the goal does not repeat the notification");
            Click(Find<Button>(active, "ResetCount"));
            for (int i = 0; i < 12; ++i) Click(increment);
            Check(messages.Count(m => m == "目标达成") == 2, "can reach the goal again after resetting");
        }
        finally { folder.Delete(true); }
    }

    private static T Find<T>(DependencyObject root, string name) where T : FrameworkElement =>
        Descendants(root).OfType<T>().Single(c => c.Name == name);

    private static IEnumerable<DependencyObject> Descendants(DependencyObject root)
    {
        foreach (var item in LogicalTreeHelper.GetChildren(root).OfType<DependencyObject>())
        {
            yield return item;
            foreach (var nested in Descendants(item)) yield return nested;
        }
    }

    private static void Click(Button button) => button.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
}
