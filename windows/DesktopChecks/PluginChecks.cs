using System;
using System.IO;
using System.Linq;
using System.Security.Cryptography;
using System.Text.Json.Nodes;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Threading;
using NotchBase.Core;
using static NotchBase.Desktop.Program;

namespace NotchBase.Desktop;

/// Exercise the standard desktop app with packages built separately against the public SDK.
internal static partial class PluginChecks
{
    private const string Counter = "org.example.counter";

    internal static void WriteWithRequirements(string output, byte[] package, params string[] capabilities)
    {
        var manifest = JsonNode.Parse(package)!.AsObject();
        manifest["format"] = 2;
        manifest["minimumHostVersion"] = capabilities.Any(c => c is "compactNotices" or "moduleLayout") ? "2.6.0" : "2.5.0";
        manifest["capabilities"] = new JsonArray(capabilities.Select(name => JsonValue.Create(name)).ToArray());
        File.WriteAllText(output, manifest.ToJsonString());
    }

    internal static void Run(string folder)
    {
        Directory.CreateDirectory(folder);
        QuotaPackage(Path.Combine(folder, "quota"));
        RecoverNamesake(Path.Combine(folder, "unregistered-timer"));
        foreach (string id in new[] { Workspace.Monitor, Workspace.Timer, Workspace.Links })
            BundledPackage(Path.Combine(folder, id), id);
        Require(!Application.Current.Windows.OfType<SettingsWindow>().Any(w => w.IsVisible),
            "the quota installation check closes its settings window");
        var first = Path.GetFullPath("Tests/Compatibility/Counter-222-Windows.notchplugin");
        RecoverCopy(Path.Combine(folder, "unregistered"), first, enabled: true);
        RecoverCopy(Path.Combine(folder, "unregistered-disabled"), first, enabled: false);
        MoreCopies(Path.Combine(folder, "overflow"));
        string WithRequirements(string source, params string[] capabilities)
        {
            var output = Path.Combine(folder, Path.GetFileName(source));
            WriteWithRequirements(output, File.ReadAllBytes(source), capabilities);
            return output;
        }
        var next = WithRequirements("build/windows/plugins/Counter-v2.notchplugin");
        string hash = Convert.ToHexStringLower(SHA256.HashData(File.ReadAllBytes(first)));
        var disk = new StateStore(folder);
        using (var app = new DesktopHost(disk, testing: true))
        {
            app.Options.ReduceMotion = true;
            app.Start(false);
            app.Panel.Session.Resize(2);
            Require(app.Commit(), "two destination pages");
            app.OpenSettings();
            Pump();
            FailedFirstInstall(app, folder);
            FailedSave(app, folder, first);
            Review(() => app.ImportModule(first), window =>
            {
                var cancel = Control<Button>(window, "DismissPlugin")!;
                Require(cancel.IsCancel && cancel.IsDefault && !window.Trusted, "native package defaults to cancel");
                Require(!Control<Button>(window, "ConfirmPlugin")!.IsEnabled, "consent gates installation");
                Require(Control<Button>(window, "CopyDiagnostic") == null, "no installed report during consent");
                Snapshot((FrameworkElement)window.Content, "plugin-preview.png");
                Control<Expander>(window, "PluginHashes")!.IsExpanded = true;
                window.UpdateLayout();
                var fingerprint = Control<TextBox>(window, "PackageHash");
                Require(fingerprint is { IsReadOnly: true } && fingerprint.Text == hash, "complete package hash available");
                Click(cancel);
            });
            var module = WithRequirements(first, "textDrop", "actions", "fileDrop");
            var review = app.Extensions.Preview(app.Workspace, module);
            Require(review.Capabilities == (PluginCapabilities.Actions | PluginCapabilities.FileDrop | PluginCapabilities.TextDrop),
                "the preview describes only the declared host entry points");
            Review(() => app.ImportModule(module), window =>
            {
                string text = string.Join("\n", SettingsChecks.Find<TextBlock>(window).Where(t => t.IsVisible).Select(t => t.Text));
                Require(text.Contains("应用要求") && text.Contains("NotchBase 2.5.0 或更高版本") &&
                    text.Contains("模块功能") && text.Contains("快捷操作、接收文件、接收文字") &&
                    text.Contains("可访问文件和网络") && !window.Trusted && !Control<Button>(window, "ConfirmPlugin")!.IsEnabled,
                    "host requirements and native execution warning are visible before trust");
                Snapshot((FrameworkElement)window.Content, "plugin-requirements.png");
                Click(Control<Button>(window, "DismissPlugin")!);
            });
            Require(!app.IsPlugin(Counter) && app.Workspace.Find(Counter) == null &&
                !File.Exists(Path.Combine(folder, "Plugins", review.PackageHash + ".notchplugin")) &&
                !File.Exists(Path.Combine(folder, "Plugins", hash + ".notchplugin")), "cancel leaves package uninstalled");
            app.TogglePreview(0);
            app.PreviewChanged();
            Review(() => app.ImportModule(first), window =>
            {
                var page = Control<ComboBox>(window, "ImportPage")!;
                Require(page.SelectedIndex == 0 && page.Items.Count == 2, "initial page picker");
                page.SelectedIndex = 1;
                Approve(window, "安装并启用");
            });
            Require(app.Workspace.Find(Counter) is { Active: true, Page: 1 } && app.HasCustomSettings(Counter),
                "approved module starts on selected page");
            var settings = app.VisibleSettings!;
            void CheckResult(string status)
            {
                settings.UpdateLayout();
                var title = app.Workspace.Info(Counter).Title;
                Require(SettingsChecks.Find<TextBlock>(settings).Any(t => t.Text == $"{status}「{title}」"),
                    $"the settings result identifies the completed action: {status}");
            }
            CheckResult("已安装");
            Snapshot((FrameworkElement)settings.Content, "plugin-installed.png");
            Click(Control<Button>(settings, "ViewImportedModule")!);
            Pump();
            Require(app.Panel.Session is { Expanded: true, Page: 1, PreviewPage: null, Pinned: false } &&
                AutomationProperties.GetName(Control<Button>(settings, "PreviewPanel")!) == "预览面板",
                "success action ends previous preview and opens imported module");
            Increment(app, "1");
            app.Options.IslandModules = [Counter];
            app.Panel.Collapse();
            Pump();
            var legacy = OverlayChecks.FindButton(app.Panel.Surface, "查看随手计数")!;
            Require(SettingsChecks.Find<TextBlock>(legacy).Any(t => t.Text == "随手计数") &&
                SettingsChecks.Find<TextBlock>(legacy).Any(t => t.Text == "\uE8EF"),
                "v2.2.2 launcher keeps the author's icon and title");
            Click(legacy);
            Pump();
            Require(app.Panel.Session.Expanded && app.Panel.Session.Page == 1,
                "v2.2.2 compact launcher opens its assigned page");
            app.Panel.Collapse();
            Require(app.ChangeModule(Counter, false) && !app.HasCustomSettings(Counter), "disable removes active settings");
            Review(() => app.ImportModule(next), window =>
            {
                Require(Control<ComboBox>(window, "ImportPage") == null, "updates keep placement");
                Snapshot((FrameworkElement)window.Content, "plugin-update.png");
                Approve(window, "确认更新");
            });
            Require(app.Workspace.Find(Counter) is { Active: false, Page: 1 } &&
                app.Extensions.InstalledPlugin(Counter) is { Version: "1.1.0", FileName: "Counter-v2.notchplugin" } &&
                !app.HasCustomSettings(Counter), "disabled update keeps switch, page and source");
            Review(() => app.InspectPlugin(Counter), ReadOnly);
            Review(() => app.ImportModule(next), ReadOnly);
            var pending = disk.Load().Plugins[Counter];
            File.Delete(Path.Combine(folder, "Plugins", pending.Info.PackageHash + ".notchplugin"));
            File.Delete(Path.Combine(folder, "Plugins", hash + ".notchplugin"));
            try { app.Extensions.Change(app.Workspace, Counter, true); }
            catch (InvalidDataException) { }
            Require(app.Extensions.InstalledPlugin(Counter)?.Diagnostic.Recovery == PluginRecovery.Reimport,
                "missing update and fallback require the original file");
            Review(() => app.ImportModule(first), window =>
            {
                Require(window.Title == "恢复原版" && Control<ComboBox>(window, "ImportPage") == null &&
                    SettingsChecks.Find<TextBlock>(window).Any(t => t.Text.Contains("1.1.0 → 1.0.0")),
                    "restoration shows both versions and retains the page");
                Snapshot((FrameworkElement)window.Content, "plugin-recovery.png");
                Approve(window, "恢复原版");
            });
            CheckResult("已恢复");
            Require(app.Workspace.Find(Counter) is { Active: false, Page: 1 } &&
                app.Extensions.InstalledPlugin(Counter)?.Version == "1.0.0" &&
                app.Options.ExtensionData[Counter]["count"] == "1", "restoring the previous file keeps data and switch");
            Review(() => app.ImportModule(next), window => Approve(window, "确认更新"));
            CheckResult("已更新");
            Review(() => app.InspectPlugin(Counter), ReadOnly);
            File.Delete(Path.Combine(folder, "Plugins", pending.Info.PackageHash + ".notchplugin"));
            Review(() => app.ImportModule(next), window => Approve(window, "重新安装"));
            CheckResult("已重新安装");
            Require(app.Workspace.Find(Counter) is { Active: false, Page: 1 } &&
                app.Options.ExtensionData[Counter]["count"] == "1", "reinstall retains the disabled counter");
            Require(app.ChangeModule(Counter, true) && app.HasCustomSettings(Counter), "re-enable updated module");
            settings.Close();
        }
        using (var reopened = new DesktopHost(new StateStore(folder), testing: true))
        {
            reopened.Start(false);
            reopened.RevealModule(Counter);
            Pump();
            Require(reopened.Panel.Session.Page == 1 && reopened.HasCustomSettings(Counter), "approved plugin restored");
            Increment(reopened, "2");
        }
        var approved = disk.Load().Plugins[Counter].Info;
        File.Delete(Path.Combine(folder, "Plugins", approved.PackageHash + ".notchplugin"));
        using (var missing = new DesktopHost(new StateStore(folder), testing: true))
        {
            missing.Start(false);
            Require(missing.Workspace.Active(Workspace.Monitor) && missing.Workspace.Find(Counter)?.Page == 1 &&
                missing.Options.ExtensionData[Counter]["count"] == "2", "missing copy leaves other modules, data and page intact");
            Review(() => missing.InspectPlugin(Counter), window =>
            {
                Require(SettingsChecks.Find<TextBlock>(window).Any(t => t.Text == "读取文件失败，请重新导入"),
                    "installed details identify a missing copy");
                Snapshot((FrameworkElement)window.Content, "plugin-diagnostic.png");
                Click(Control<Button>(window, "DismissPlugin")!);
            });
        }
        using (var safe = new DesktopHost(new StateStore(folder), testing: true, safeMode: true))
        {
            safe.Start(false);
            var report = safe.Extensions.InstalledPlugin(Counter)!;
            string? copied = null;
            Review(() => new PluginReviewWindow(report, copy: value => copied = value).ShowDialog(), window =>
            {
                Click(Control<Button>(window, "CopyDiagnostic")!);
                Require(copied == report.DiagnosticText && copied != null && copied.Contains("读取文件") &&
                    copied.Contains("1.1.0") && !copied.Contains("随手计数") && !copied.Contains(".notchplugin"),
                    "the safe-mode button copies the redacted report without touching the user's clipboard");
                Click(Control<Button>(window, "DismissPlugin")!);
            });
            safe.Panel.Open(1);
            Pump();
            Require(safe.IsPlugin(Counter) && !safe.HasCustomSettings(Counter) &&
                OverlayChecks.FindButton(safe.Panel.Surface, "加一次") == null, "safe mode skips native code");
            safe.OpenSettings();
            Pump();
            Require(safe.ChangeModule(Counter, false), "safe mode allows disable");
            safe.Extensions.Change(safe.Workspace, Counter, null);
            Require(!safe.IsPlugin(Counter) && safe.Workspace.Find(Counter) == null &&
                !safe.Options.ExtensionData.ContainsKey(Counter), "remove installed module and its settings");
            safe.VisibleSettings?.Close();
        }
        var plugins = Path.Combine(folder, "Plugins");
        Require(new StateStore(folder).Load().Plugins.Count == 0 &&
            (!Directory.Exists(plugins) || !Directory.EnumerateFiles(plugins, "*.notchplugin").Any()) &&
            File.Exists(first) && File.Exists(next), "uninstall retains original files only");
        Console.WriteLine("PASS WPF module consent, page, update, restore, safe mode and removal");
    }

    private static void Increment(DesktopHost app, string count)
    {
        Click(OverlayChecks.FindButton(app.Panel.Surface, "加一次")!);
        Require(app.Options.ExtensionData[Counter]["count"] == count, "SDK interaction " + count);
    }

    private static void MoreCopies(string folder)
    {
        string? selected = null;
        var files = Directory.CreateDirectory(Path.Combine(folder, "Plugins"));
        for (int i = 0; i <= Workspace.MaxPlugins; ++i)
            File.WriteAllText(Path.Combine(files.FullName, $"{i:x64}.notchplugin"), "incomplete");
        using var host = new DesktopHost(new StateStore(folder), testing: true) { RevealRecord = path => selected = path };
        host.Start(false);
        host.OpenSettings();
        Pump();
        var settings = host.VisibleSettings!;
        Click(Control<Button>(settings, "InspectCopies")!);
        Button? More() => SettingsChecks.Find<Button>(settings).SingleOrDefault(b => Equals(b.Content, "查看文件夹"));
        for (int i = 0; i < 60 && More() == null; ++i) PumpFor(50);
        Require(More() != null, "a full list offers access to the first extra file");
        Click(More()!);
        Require(selected == Path.Combine(files.FullName, $"{Workspace.MaxPlugins:x64}.notchplugin") &&
            !host.Options.Plugins.Any(), "the link selects the first extra copy without importing it");
        settings.Close();
    }

    private static void RecoverCopy(string folder, string source, bool enabled)
    {
        var disk = new StateStore(folder);
        using (var original = new DesktopHost(disk, testing: true))
        {
            original.Workspace.Resize(2);
            var review = original.Extensions.Preview(original.Workspace, source);
            original.Extensions.Install(original.Workspace, review, 1);
            if (!enabled) original.Extensions.Change(original.Workspace, Counter, false);
        }
        var profile = disk.Load();
        var hash = profile.Plugins[Counter].Info.PackageHash;
        profile.Plugins.Clear();
        profile.ExtensionData[Counter] = new() { ["count"] = "6" };
        disk.Save(profile);
        using (var safe = new DesktopHost(disk, testing: true, safeMode: true))
            Require(safe.UnregisteredCopies.Count == 0 && !safe.IsPlugin(Counter), "safe mode offers no recovery install");
        using (var app = new DesktopHost(disk, testing: true))
        {
            app.Start(false);
            app.OpenSettings();
            Pump();
            var settings = app.VisibleSettings!;
            var copy = app.UnregisteredCopies.Single();
            Require(!app.IsPlugin(Counter) && copy.Hash == hash, "missing approval stays inactive");
            Click(Control<Button>(settings, "InspectCopies")!);
            Button? ReviewAction() => Control<Button>(settings, "ReviewCopy-" + hash);
            for (int i = 0; i < 60 && ReviewAction() == null; ++i) PumpFor(50);
            Require(ReviewAction() != null, "an unregistered package is available for review");
            if (enabled) Snapshot((FrameworkElement)settings.Content, "unregistered-copy.png");
            Review(() => Click(ReviewAction()!), window =>
            {
                Require(!window.Trusted && !Control<Button>(window, "ConfirmPlugin")!.IsEnabled &&
                    Control<ComboBox>(window, "ImportPage") == null, "the saved position is retained, approval is renewed");
                Click(Control<Button>(window, "DismissPlugin")!);
            });
            Require(!app.IsPlugin(Counter) && disk.Load().Plugins.Count == 0 &&
                disk.Load().Order.Any(m => m.Id == Counter && m.Page == 1 && m.Enabled == enabled),
                "cancel preserves the layout and switch without authorizing code");
            Review(() => Click(ReviewAction()!), window => Approve(window, enabled ? "安装并启用" : "安装并保持停用"));
            Require(app.Workspace.Find(Counter) is { Page: 1, Removed: false } slot && slot.Enabled == enabled &&
                app.HasCustomSettings(Counter) == enabled && app.UnregisteredCopies.Count == 0,
                "approved copy rejoins its page with the announced switch state");
            settings.Close();
        }
        using var reopened = new DesktopHost(new StateStore(folder), testing: true, confirm: (_, _) => true);
        reopened.Start(false);
        Require(reopened.IsPlugin(Counter) && reopened.Workspace.Find(Counter) is { Page: 1, Removed: false } restored &&
            restored.Enabled == enabled && reopened.HasCustomSettings(Counter) == enabled &&
            reopened.Options.ExtensionData[Counter]["count"] == "6",
            "reopen keeps the approved module's switch, page and surviving data");
        Require(reopened.ChangeModule(Counter, null) && reopened.UnregisteredCopies.Count == 0 &&
            !disk.Load().Plugins.ContainsKey(Counter), "intentional removal does not become a recovery suggestion");
    }

    private static void FailedSave(DesktopHost app, string folder, string path)
    {
        var review = app.Extensions.Preview(app.Workspace, path);
        var before = File.ReadAllBytes(Path.Combine(folder, "settings.json"));
        using (File.Open(Path.Combine(folder, "profile.lock"), FileMode.Open, FileAccess.ReadWrite, FileShare.None))
        {
            try { app.Extensions.Install(app.Workspace, review); }
            catch (IOException) { }
        }
        Require(review.InstallFailed && review.Diagnostic.Stage == PluginStage.Save &&
            !app.IsPlugin(Counter) && before.SequenceEqual(File.ReadAllBytes(Path.Combine(folder, "settings.json"))),
            "busy storage keeps the original profile and reports a failed installation");
        Review(() => new PluginReviewWindow(review).ShowDialog(), window =>
        {
            Require(SettingsChecks.Find<TextBlock>(window).Any(t => t.Text.Contains("重试")) &&
                !review.DiagnosticText!.Contains(folder), "the failed install offers a retry path and a shareable diagnostic");
            Click(Control<Button>(window, "DismissPlugin")!);
        });
    }

    private static void FailedFirstInstall(DesktopHost app, string folder)
    {
        const string mode = "NOTCHBASE_TEST_PLUGIN_MODE";
        string? original = Environment.GetEnvironmentVariable(mode);
        var path = Path.Combine(folder, "probe-private.notchplugin");
        var dll = File.ReadAllBytes(Path.Combine(AppContext.BaseDirectory, "PluginFixture.dll"));
        File.WriteAllBytes(path, PluginFile.Pack(dll, "Example", "1.0.0"));
        var review = app.Extensions.Preview(app.Workspace, path);
        try
        {
            Environment.SetEnvironmentVariable(mode, "activation");
            app.Extensions.Install(app.Workspace, review);
            throw new InvalidOperationException("Expected the first activation to fail");
        }
        catch (IOException) { }
        finally { Environment.SetEnvironmentVariable(mode, original); }

        string? copied = null;
        Review(() => new PluginReviewWindow(review, pages: 2, copy: value => copied = value).ShowDialog(), window =>
        {
            Require(window.Title == "安装失败" && !window.Trusted &&
                Control<CheckBox>(window, "TrustPlugin") == null && Control<ComboBox>(window, "ImportPage") == null &&
                Control<Button>(window, "ConfirmPlugin") == null, "first failure offers information without a second consent");
            Click(Control<Button>(window, "CopyDiagnostic")!);
            Require(copied != null && copied.Contains("加载模块") && copied.Contains("未安装") &&
                copied.Contains(review.Id) && !copied.Contains("probe-private") && !copied.Contains("987"),
                "only the sanitized first failure can be copied");
            Click(Control<Button>(window, "DismissPlugin")!);
        });
        var saved = new StateStore(folder).Load();
        Require(!app.IsPlugin(review.Id) && !saved.Plugins.ContainsKey(review.Id) &&
            !saved.ExtensionData.ContainsKey(review.Id) && app.Workspace.Find(review.Id) == null &&
            !File.Exists(Path.Combine(folder, "Plugins", review.PackageHash + ".notchplugin")),
            "first failure leaves no installed copy, draft, placement or approval");
    }

    private static void ReadOnly(PluginReviewWindow window)
    {
        var labels = SettingsChecks.Find<TextBlock>(window).Select(t => t.Text).ToList();
        Require(labels.Contains("应用要求") && labels.Contains("NotchBase 2.5.0 或更高版本") && !labels.Contains("模块功能"),
            "installed details retain the minimum version and omit an empty feature list");
        Require(Control<Button>(window, "CopyDiagnostic") != null &&
            SettingsChecks.Find<TextBlock>(window).Any(t => t.Text == "最近一次正常加载") &&
            !SettingsChecks.Find<TextBlock>(window).Any(t => t.Text == "最近问题"),
            "healthy installed details offer a diagnostic with no error row");
        Require(Control<CheckBox>(window, "TrustPlugin") == null && Control<Button>(window, "ConfirmPlugin") == null,
            "installed package is informational");
        Click(Control<Button>(window, "DismissPlugin")!);
    }

    private static void RecoverNamesake(string folder)
    {
        const string id = Workspace.Timer;
        string package = Path.GetFullPath($"build/windows/plugins/{id}-1.0.0.notchplugin");
        var disk = new StateStore(folder);
        using (var app = new DesktopHost(disk, testing: true))
        {
            app.Workspace.Resize(3);
            app.Options.ExtensionData[id] = new() { ["FocusSeconds"] = "99" };
            app.Workspace.Change(id, null, disk);
            var review = app.Extensions.Preview(app.Workspace, package);
            app.Extensions.Install(app.Workspace, review, 2);
        }
        var profile = disk.Load();
        profile.Plugins.Remove(id);
        profile.ExtensionData[id] = new() { ["FocusSeconds"] = "77" };
        disk.Save(profile);
        using var recovered = new DesktopHost(new StateStore(folder), testing: true);
        recovered.Start(false);
        var model = recovered.Workspace;
        var copy = recovered.UnregisteredCopies.Single();
        var preview = recovered.Extensions.Preview(model, copy.Path, copy.Hash);
        Require(!model.Active(id) && !recovered.IsPlugin(id) && preview.RetainedPlacement is (2, true) &&
            recovered.Options.ExtensionData[id]["FocusSeconds"] == "99", "choose a source before reusing either profile");
        recovered.Extensions.Install(model, preview);
        Require(model.Find(id) is { Active: true, Page: 2, Imported: true } &&
            disk.Load().ExtensionData[id]["FocusSeconds"] == "77", "reapproval stages the previous import's settings");
        recovered.Extensions.Change(model, id, null);
        Require(!model.Active(id) && disk.Load().ExtensionData[id]["FocusSeconds"] == "99",
            "removing the import still restores its bundled namesake's settings");
    }

    private static void QuotaPackage(string folder)
    {
        const string id = "dev.notchbase.ai-quota";
        var manifest = JsonNode.Parse(File.ReadAllText("windows/Modules/AIQuota/module.json"))!;
        var version = manifest["version"]!.GetValue<string>();
        string package = Path.GetFullPath($"build/release/NotchBase-AIQuota-v{version}-Windows-x64.notchplugin");
        var disk = new StateStore(folder);
        using (var app = new DesktopHost(disk, testing: true))
        {
            app.Start(false);
            var space = app.Workspace;
            Require(space.Active(id) && !app.IsPlugin(id) && app.HasCustomSettings(id), "quota ships enabled");
            bool blocked = false;
            try { _ = app.Extensions.Preview(space, package); }
            catch (InvalidDataException error) { blocked = error.Message.Contains("随附版"); }
            Require(blocked, "installed quota cannot be silently replaced");
            space.Resize(2);
            space.Change(id, null, disk);
            app.Extensions.Sync(space);
            app.OpenSettings();
            var settings = app.VisibleSettings ?? throw new InvalidOperationException("Missing quota import settings");
            try
            {
                Pump();
                Review(() => app.ImportModule(package), window =>
                {
                    Require(!window.Trusted && !app.IsPlugin(id), "independent module still requires approval");
                    Control<ComboBox>(window, "ImportPage")!.SelectedIndex = 1;
                    Approve(window, "安装并启用");
                });
                Require(app.IsPlugin(id) && space.Find(id) is { Active: true, Imported: true, Page: 1 } &&
                    app.HasCustomSettings(id), "approved quota opens on the selected page");
            }
            finally { settings.Close(); }
        }
        using var next = new DesktopHost(new StateStore(folder), testing: true);
        next.Start(false);
        Require(next.IsPlugin(id) && next.Workspace.Modules.Count(p => p.Id == id) == 1 &&
            next.HasCustomSettings(id), "no duplicate after restart");
        next.Extensions.Change(next.Workspace, id, null);
        Require(!next.IsPlugin(id) && next.Workspace.Find(id) is { Removed: true }, "offer bundled restore");
        next.Workspace.Restore(id);
        next.Extensions.Sync(next.Workspace);
        Require(next.Workspace.Active(id) && next.HasCustomSettings(id), "restored bundled quota");
    }

    private static void Approve(PluginReviewWindow window, string action)
    {
        var confirm = Control<Button>(window, "ConfirmPlugin")!;
        var trust = Control<CheckBox>(window, "TrustPlugin")!;
        Require(!confirm.IsEnabled && !confirm.IsDefault && Equals(confirm.Content, action), action);
        trust.IsChecked = true;
        Require(confirm.IsEnabled && confirm.IsDefault && window.Trusted, "explicit consent enables action");
        trust.IsChecked = false;
        Require(!confirm.IsEnabled && !confirm.IsDefault && !window.Trusted, "withdraw consent");
        trust.IsChecked = true;
        Click(confirm);
    }

    private static void Review(Action open, Action<PluginReviewWindow> inspect)
    {
        Exception? error = null;
        bool visited = false;
        Dispatcher.CurrentDispatcher.InvokeAsync(() =>
        {
            var window = Application.Current.Windows.OfType<PluginReviewWindow>().FirstOrDefault(w => w.IsVisible);
            if (window == null) return;
            try
            {
                visited = true;
                window.UpdateLayout();
                inspect(window);
            }
            catch (Exception e) { error = e; }
            finally { if (window.IsVisible) window.Close(); }
        }, DispatcherPriority.Background);
        open();
        if (error != null) throw new InvalidOperationException("Plugin review check failed", error);
        Require(visited, "plugin review opened");
        Pump();
    }

    private static void Click(Button button) => button.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
}
